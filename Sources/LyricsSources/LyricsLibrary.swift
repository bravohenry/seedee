import Foundation
import LyricsCore

public enum LyricsAnswer: Equatable, Sendable {
    case found(FoundLyrics)
    case notFound
    /// 纯音乐，本来就没有歌词。
    case instrumental
    /// 用户选择了这首歌或这张专辑不显示歌词。
    case hidden
}

/// 查找歌词的入口：用户的决定 → 用户自己放的文件 → 缓存 → 联网。
public actor LyricsLibrary {
    /// 用户把 "歌名 - 歌手.lrc"、".lrcx" 或 ".ttml" 放在这里，优先于联网结果，且不会被改动。
    public private(set) var userDirectory: URL
    public static let defaultUserDirectory = URL.applicationSupportDirectory.appending(path: "Seedee/Lyrics", directoryHint: .isDirectory)
    private let cacheDirectory: URL
    private let decisions: TrackDecisions
    private let sources: [any LyricsSource]
    private let patience: Duration
    /// 歌名或歌手是译名时，给出原来的写法。
    private let originalNames: @Sendable (TrackQuery) async -> [Track]

    public init(userDirectory: URL = defaultUserDirectory) throws {
        let files = FileManager.default
        let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "Seedee", directoryHint: .isDirectory)
        let caches = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "Seedee", directoryHint: .isDirectory)
        try self.init(
            userDirectory: userDirectory, supportDirectory: support, cacheDirectory: caches,
            sources: Self.sources(cacheDirectory: caches, dictionaries: Bundle.main.url(forResource: "OpenCC", withExtension: nil)),
            originalNames: OriginalNames.tracks)
    }

    /// 一样好时取排在前面的：人工校对过的，带译文的，开放授权的。
    static func sources(cacheDirectory: URL, dictionaries: URL?) -> [any LyricsSource] {
        [AMLLSource(cacheDirectory: cacheDirectory), NetEaseSource(), LRCLIBSource(dictionaries: dictionaries), QQMusicSource()]
    }

    /// `patience`：已经有一个来源找到歌词后，再等其他来源多久。只有逐行的时，最多等两倍。
    init(
        userDirectory: URL, supportDirectory: URL, cacheDirectory: URL, sources: [any LyricsSource], patience: Duration = .seconds(1.5),
        originalNames: @escaping @Sendable (TrackQuery) async -> [Track] = { _ in [] }
    ) throws {
        self.userDirectory = userDirectory
        self.cacheDirectory = cacheDirectory
        self.sources = sources
        self.patience = patience
        self.originalNames = originalNames
        try FileManager.default.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        decisions = try TrackDecisions(directory: supportDirectory.appending(path: "Decisions", directoryHint: .isDirectory))
    }

    public func setUserDirectory(_ directory: URL) { userDirectory = directory }

    // MARK: 自动查找

    /// 只有所有来源都明确答复"没有"才返回 `.notFound`；有来源出错且没找到时抛出。
    /// `audioFile` 是正在播放的本地音乐文件，旁边同名的歌词优先于歌词文件夹。
    public func lyrics(for query: TrackQuery, audioFile: URL? = nil, ignoringCache: Bool = false) async throws -> LyricsAnswer {
        let decision = decisions[query.track]
        if case .chosen(let lyrics) = decision { return .found(lyrics) }
        if decision == .hidden || decisions.isAlbumHidden(query.track) { return .hidden }

        let places = [
            audioFile.map { ($0.deletingLastPathComponent(), $0.deletingPathExtension().lastPathComponent) },
            (userDirectory, Self.fileName(for: query.track)),
        ].compactMap(\.self)
        for (directory, name) in places {
            if let local = localLyrics(in: directory, named: name, for: query.track), !isRejected(local, for: query.track) {
                return .found(local)
            }
        }
        let cacheFile = cacheFile(for: query)
        if !ignoringCache, let data = try? Data(contentsOf: cacheFile),
           let cached = try? JSONDecoder().decode([FoundLyrics].self, from: data) {
            return best(of: cached, for: query.track)
        }

        let (candidates, error) = await gather(query)
        try Task.checkCancellation()
        // 有来源没答复时，这可能不是最好的结果，不写缓存，下次再查。
        if error == nil, !candidates.isEmpty { try? JSONEncoder().encode(candidates).write(to: cacheFile, options: .atomic) }
        let answer = best(of: candidates, for: query.track)
        if let error, answer == .notFound { throw error }
        return answer
    }

    /// 等候期间用户可能刚好做了决定，所以现读。
    private func isRejected(_ lyrics: FoundLyrics, for track: Track) -> Bool {
        guard case .rejected(let ids) = decisions[track] else { return false }
        return ids.contains(lyrics.id)
    }

    private func best(of candidates: [FoundLyrics], for track: Track) -> LyricsAnswer {
        let rejected = candidates.filter { isRejected($0, for: track) }
        // 说过一份不对，和它一样的几份也跳过，否则换了等于没换。
        if let first = candidates.first(where: { candidate in
            !candidate.isInstrumental && !isRejected(candidate, for: track) && !rejected.contains { LyricsRanking.isSame($0, candidate) }
        }) { return .found(first) }
        // 有些现场没人写歌词，也被标成"纯音乐"，不能信。
        return !candidates.isEmpty && candidates.allSatisfy(\.isInstrumental) && !TrackMatching.isLive(track) ? .instrumental : .notFound
    }

    /// 够好了，不用再换原名查。中文歌名配着英文歌手名时，用原名多半能找到逐字的，所以逐行的还不算。
    private static func isSettled(_ candidates: some Sequence<FoundLyrics>, for track: Track) -> Bool {
        let hasTranslatedArtist = TrackMatching.isLatin(track.artist) && !TrackMatching.isLatin(track.title)
        return candidates.contains { $0.match >= 0.85 && (!hasTranslatedArtist || $0.lyrics.isWordSynced) }
    }

    /// 查不到或没把握时，换成歌名和歌手原来的写法再查。
    func gather(_ query: TrackQuery) async -> (candidates: [FoundLyrics], error: (any Error)?) {
        let first = await collect(query)
        guard !Self.isSettled(first.candidates, for: query.track) else { return first }
        let names = await originalNames(query)
        guard !names.isEmpty else { return first }
        // 知道原名之后，刚才因为文字不同没法比较的歌手就能比较了，只留下对得上的。
        var candidates = first.candidates.filter { found in
            TrackMatching.isLatin(found.artist) || names.contains {
                TrackMatching.score($0, duration: query.duration, titles: [found.title], artists: [found.artist], candidateDuration: found.duration) != nil
            }
        }
        var error = first.error
        for name in names where !Self.isSettled(candidates, for: query.track) {
            let other = await collect(TrackQuery(track: name, duration: query.duration))
            candidates = LyricsRanking.ordered(candidates + other.candidates, duration: query.duration)
            error = error ?? other.error
        }
        return (candidates, error)
    }

    /// 同时问所有来源，按好坏排序。`error` 不为空表示有来源没答复。
    private func collect(_ query: TrackQuery) async -> (candidates: [FoundLyrics], error: (any Error)?) {
        enum Event { case answer(Int, Result<[FoundLyrics], any Error>), timeout }
        return await withTaskGroup(of: Event.self) { [sources, patience] group in
            for (index, source) in sources.enumerated() {
                group.addTask {
                    do { return .answer(index, .success(try await source.candidates(for: query, scope: .matching))) }
                    catch { return .answer(index, .failure(error)) }
                }
            }
            var candidates = [[FoundLyrics]](repeating: [], count: sources.count)
            var firstError: (any Error)?
            var pending = sources.count
            var timersStarted = 0
            func startTimer() {
                timersStarted += 1
                group.addTask {
                    try? await Task.sleep(for: patience)
                    return .timeout
                }
            }
            while pending > 0, let event = await group.next() {
                switch event {
                case .answer(let index, .success(let found)):
                    pending -= 1
                    candidates[index] = found
                    if !found.isEmpty, timersStarted == 0 { startTimer() }
                case .answer(_, .failure(let error)):
                    pending -= 1
                    firstError = firstError ?? error
                // 还没有逐字的就再等一轮，没答复的那家可能有。
                case .timeout where timersStarted == 1 && !candidates.joined().contains { $0.lyrics.isWordSynced }:
                    startTimer()
                case .timeout:
                    firstError = firstError ?? URLError(.timedOut)
                    pending = 0
                }
            }
            group.cancelAll()
            return (LyricsRanking.ordered(candidates.flatMap(\.self), duration: query.duration), firstError)
        }
    }

    // MARK: 用户的决定

    /// 手动搜索，从像到不像，相同的只留一份。每有一个来源答复就给出一份到目前为止的完整列表，不用等最慢的。
    /// 所有来源都出错时抛出。
    public nonisolated func search(_ query: TrackQuery) -> AsyncThrowingStream<[FoundLyrics], any Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [sources, originalNames] in
                var all = [[FoundLyrics]](repeating: [], count: sources.count)
                var firstError: (any Error)?
                var hasAnswer = false
                func ask(_ query: TrackQuery) async {
                    await withTaskGroup(of: (index: Int, result: Result<[FoundLyrics], any Error>).self) { group in
                        for (index, source) in sources.enumerated() {
                            group.addTask {
                                do { return (index, .success(try await source.candidates(for: query, scope: .anything))) }
                                catch { return (index, .failure(error)) }
                            }
                        }
                        for await (index, result) in group {
                            switch result {
                            case .success(let found):
                                hasAnswer = true
                                all[index] += found.filter { !$0.isInstrumental }
                                continuation.yield(LyricsRanking.distinct(LyricsRanking.ordered(all.flatMap(\.self), duration: query.duration)))
                            case .failure(let error):
                                firstError = firstError ?? error
                            }
                        }
                    }
                }
                await ask(query)
                if !Self.isSettled(all.joined(), for: query.track) {
                    for name in await originalNames(query) { await ask(TrackQuery(track: name, duration: query.duration)) }
                }
                continuation.finish(throwing: hasAnswer ? nil : firstError)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 以后这首歌都用这一份。之前隐藏过这首歌或整张专辑时，只恢复这一首。
    public func choose(_ lyrics: FoundLyrics, for track: Track) throws {
        try decisions.set(.chosen(lyrics), for: track)
    }

    /// 这份不对。之后的 `lyrics(for:)` 会给出下一份。
    public func reject(_ lyrics: FoundLyrics, for track: Track) throws {
        var ids: Set<String> = [lyrics.id]
        if case .rejected(let previous) = decisions[track] { ids.formUnion(previous) }
        try decisions.set(.rejected(ids), for: track)
    }

    public func hide(_ track: Track) throws { try decisions.set(.hidden, for: track) }

    public func hideAlbum(of track: Track) throws { try decisions.setAlbumHidden(true, of: track) }

    /// 忘掉对这首歌和这张专辑的决定，回到自动查找。
    public func reset(_ track: Track) throws {
        try decisions.set(nil, for: track)
        try decisions.setAlbumHidden(false, of: track)
    }

    // MARK: 文件

    private func localLyrics(in directory: URL, named name: String, for track: Track) -> FoundLyrics? {
        for format in [LyricsFormat.ttml, .lrcx, .lrc] {
            let file = directory.appending(path: "\(name).\(format.rawValue)")
            if let text = try? String(contentsOf: file, encoding: .utf8), let lyrics = format.parse(text) {
                return FoundLyrics(lyrics: lyrics, source: "本地文件", title: track.title, artist: track.artist, match: 1)
            }
        }
        return nil
    }

    /// 与 LyricsX 的命名相同，它存下的歌词可以直接复制过来用。
    public static func fileName(for track: Track) -> String {
        "\(track.title) - \(track.artist)".replacing("/", with: ":")
    }

    private func cacheFile(for query: TrackQuery) -> URL {
        let duration = query.duration.map { String(Int($0.rounded())) } ?? ""
        // 最前面的数字在增加来源或改了挑选办法后加一，以前查过的歌才会重新查。
        let key = ["4", query.track.title, query.track.artist, query.track.album, duration].joined(separator: "\n")
        return cacheDirectory.appending(path: "\(digest(key)).json")
    }
}
