import Foundation
import LyricsCore
import Testing
@testable import LyricsSources

private let track = Track(title: "晴天", artist: "周杰伦", album: "叶惠美")
private let query = TrackQuery(track: track, duration: 269)

private func found(_ text: String, match: Double = 1) -> FoundLyrics {
    FoundLyrics(
        lyrics: Lyrics(lines: [LyricLine(text: text, start: 1)])!, source: "测试", title: track.title, artist: track.artist, match: match)
}

private final class FakeSource: LyricsSource, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private let answer: @Sendable (TrackQuery) async throws -> [FoundLyrics]
    init(_ answer: @escaping @Sendable () async throws -> [FoundLyrics]) { self.answer = { _ in try await answer() } }
    init(for answer: @escaping @Sendable (TrackQuery) async throws -> [FoundLyrics]) { self.answer = answer }
    var callCount: Int { lock.withLock { calls } }
    func candidates(for query: TrackQuery, scope: SearchScope) async throws -> [FoundLyrics] {
        lock.withLock { calls += 1 }
        return try await answer(query)
    }
}

/// 每个测试一个临时目录；`library` 可以反复打开，模拟重启应用。
private struct Sandbox {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    func library(
        _ sources: any LyricsSource..., patience: Duration = .seconds(5), originalNames: @escaping @Sendable (TrackQuery) async -> [Track] = { _ in [] }
    ) throws -> LyricsLibrary {
        try LyricsLibrary(
            userDirectory: directory.appending(path: "lyrics"), supportDirectory: directory.appending(path: "support"), cacheDirectory: directory.appending(path: "cache"),
            sources: sources, patience: patience, originalNames: originalNames)
    }
}

@Test func 换一份给出下一个候选且重启后仍记得() async throws {
    let sandbox = Sandbox()
    let source = FakeSource { [found("差", match: 0.6), found("好"), found("好")] }
    let library = try sandbox.library(source)
    #expect(try await library.lyrics(for: query) == .found(found("好")))
    try await library.reject(found("好"), for: track)
    #expect(try await library.lyrics(for: query) == .found(found("差", match: 0.6)))
    try await library.reject(found("差", match: 0.6), for: track)
    #expect(try await sandbox.library(source).lyrics(for: query) == .notFound)
    #expect(source.callCount == 1) // 换一份用缓存，不再联网
    try await library.reset(track)
    #expect(try await library.lyrics(for: query) == .found(found("好")))
}

@Test func 手动选定的优先于本地文件和隐藏的专辑() async throws {
    let sandbox = Sandbox()
    let library = try sandbox.library(FakeSource { [found("自动")] })
    try "[00:01.00]文件".write(
        to: sandbox.directory.appending(path: "lyrics/晴天 - 周杰伦.lrc"), atomically: true, encoding: .utf8)
    guard case .found(let local) = try await library.lyrics(for: query) else { Issue.record("没有读到本地文件"); return }
    #expect(local.lyrics.lines[0].text == "文件")

    try "[00:01.00]旁边".write(to: sandbox.directory.appending(path: "01.lrc"), atomically: true, encoding: .utf8)
    let audio = sandbox.directory.appending(path: "01.m4a")
    guard case .found(let beside) = try await library.lyrics(for: query, audioFile: audio) else { Issue.record("没有读到旁边的文件"); return }
    #expect(beside.lyrics.lines[0].text == "旁边")

    try await library.hideAlbum(of: track)
    #expect(try await library.lyrics(for: query) == .hidden)
    let sibling = TrackQuery(track: Track(title: "东风破", artist: "周杰伦", album: "叶惠美"), duration: nil)
    #expect(try await library.lyrics(for: sibling) == .hidden)
    try await library.choose(found("手选"), for: track)
    #expect(try await sandbox.library().lyrics(for: query) == .found(found("手选")))
    #expect(try await library.lyrics(for: sibling) == .hidden)
}

@Test func 有来源出错时用找到的但不缓存() async throws {
    let sandbox = Sandbox()
    let good = FakeSource { [found("好")] }
    let broken = FakeSource { throw URLError(.notConnectedToInternet) }
    let library = try sandbox.library(good, broken)
    #expect(try await library.lyrics(for: query) == .found(found("好")))
    _ = try await library.lyrics(for: query)
    #expect(good.callCount == 2)
    await #expect(throws: URLError.self) { try await sandbox.library(FakeSource { [] }, broken).lyrics(for: query) }
}

@Test func 一个来源很慢时不一直等() async throws {
    let slow = FakeSource {
        try await Task.sleep(for: .seconds(30))
        return [found("慢")]
    }
    let library = try Sandbox().library(FakeSource { [found("快")] }, slow, patience: .milliseconds(50))
    let started = ContinuousClock.now
    #expect(try await library.lyrics(for: query) == .found(found("快")))
    #expect(ContinuousClock.now - started < .seconds(5))
}

@Test func 一样好时取排在前面的来源而不是先答复的() async throws {
    let slow = FakeSource {
        try await Task.sleep(for: .milliseconds(100))
        return [found("校对过的")]
    }
    let library = try Sandbox().library(slow, FakeSource { [found("先答复的")] })
    #expect(try await library.lyrics(for: query) == .found(found("校对过的")))
}

@Test func 手动搜索逐步给出结果且部分来源出错不算失败() async throws {
    let library = try Sandbox().library(
        FakeSource { [found("像", match: 0)] },
        FakeSource {
            try await Task.sleep(for: .milliseconds(100))
            return [found("对")]
        },
        FakeSource { throw URLError(.timedOut) })
    var updates: [[String]] = []
    for try await list in library.search(query) { updates.append(list.map { $0.lyrics.lines[0].text }) }
    #expect(updates == [["像"], ["对", "像"]])
    await #expect(throws: URLError.self) {
        for try await _ in try Sandbox().library(FakeSource { throw URLError(.timedOut) }).search(query) {}
    }
}

@Test func 只差零点几秒的算同一份差得多的不算() {
    func timed(_ text: String, _ start: Double) -> FoundLyrics {
        FoundLyrics(lyrics: Lyrics(lines: [LyricLine(text: text, start: start)])!, source: "测试", title: "", artist: "", match: 1)
    }
    let distinct = LyricsRanking.distinct([timed("Hello, world", 1), timed("hello world", 1.2), timed("Hello, world", 3), timed("别的", 1)])
    #expect(distinct.map { $0.lyrics.lines[0].start } == [1, 3, 1])
}

/// 每句隔 5 秒，从 `start` 开始。
private func song(_ lines: [String], from start: Double, artist: String = track.artist, match: Double = 1, source: String = "测试") -> FoundLyrics {
    FoundLyrics(
        lyrics: Lyrics(lines: lines.enumerated().map { LyricLine(text: $1, start: start + Double($0) * 5) })!, source: source,
        title: track.title, artist: artist, duration: 269, match: match)
}

@Test func 歌名是译名时按原名再查() async throws {
    let english = TrackQuery(track: Track(title: "Sunny Day", artist: "Jay Chou", album: "叶惠美"), duration: 269)
    let source = FakeSource(for: { $0.track.title == "晴天" ? [found("对")] : [] })
    let library = try Sandbox().library(source, originalNames: { _ in [track] })
    #expect(try await library.lyrics(for: english) == .found(found("对")))
    var results: [FoundLyrics] = []
    for try await list in library.search(english) { results = list }
    #expect(results == [found("对")])
}

@Test func 知道原名后不用别人唱的() async throws {
    let english = TrackQuery(track: Track(title: "晴天", artist: "Jay Chou", album: "叶惠美"), duration: 269)
    let other = song(["一", "二", "三"], from: 1, artist: "孙焱彬", match: 0.6)
    let unsure = FakeSource(for: { $0.track.artist == "Jay Chou" ? [other] : [] })
    #expect(try await Sandbox().library(unsure).lyrics(for: english) == .found(other))
    #expect(try await Sandbox().library(unsure, originalNames: { _ in [track] }).lyrics(for: english) == .notFound)
}

@Test func 纯音乐不算没有找到也不挡住真的歌词() async throws {
    let notice = found("纯音乐，请欣赏")
    #expect(try await Sandbox().library(FakeSource { [notice] }).lyrics(for: query) == .instrumental)
    #expect(try await Sandbox().library(FakeSource { [notice] }, FakeSource { [found("对")] }).lyrics(for: query) == .found(found("对")))
}

@Test func 时间与多数对不上的排在后面换一份时跳过相同的() async throws {
    let lines = ["窗边的旧相机", "把每个雨天都收着", "巷口的脚踏车", "绕了一圈又回到这里"]
    let late = song(lines, from: 40, source: "错")
    let good = song(lines, from: 29, source: "甲")
    // 断句不同，时间差零点几秒，看起来没有区别。
    let similar = song(lines + ["啦啦"], from: 29.3, source: "乙")
    let library = try Sandbox().library(FakeSource { [late] }, FakeSource { [good] }, FakeSource { [similar] })
    #expect(try await library.lyrics(for: query) == .found(good))
    try await library.reject(good, for: track)
    #expect(try await library.lyrics(for: query) == .found(late))
}

@Test func 逐字的另一个版本不排到正在播放的版本前面() async throws {
    func version(_ start: Double, match: Double, isWordSynced: Bool) -> FoundLyrics {
        let lines = ["窗边的旧相机", "把每个雨天都收着", "巷口的脚踏车"].enumerated().compactMap { index, text in
            let start = start + Double(index) * 5
            return isWordSynced
                ? LyricLine(words: text.enumerated().map { LyricWord(text: String($1), start: start + Double($0) * 0.5, end: start + Double($0) * 0.5 + 0.5) }, end: start + 5)
                : LyricLine(text: text, start: start)
        }
        return FoundLyrics(lyrics: Lyrics(lines: lines)!, source: "测试", title: track.title, artist: track.artist, duration: 269, match: match)
    }
    let playing = version(12, match: 1, isWordSynced: false)
    // 两家都有不插电版，互相印证，也还是另一个版本。
    let others = [version(8, match: 0.77, isWordSynced: true), version(8.1, match: 0.77, isWordSynced: true)]
    #expect(LyricsRanking.ordered(others + [playing], duration: 269).first == playing)
    let sameVersion = version(12, match: 0.85, isWordSynced: true)
    #expect(LyricsRanking.ordered([playing, sameVersion], duration: 269).first == sameVersion)
}

/// 每句隔 5 秒，每个字都有时间。
private func wordSynced(_ lines: [String], from start: Double, match: Double = 1, source: String) -> FoundLyrics {
    let lines = lines.enumerated().compactMap { index, text in
        let start = start + Double(index) * 5
        return LyricLine(words: text.enumerated().map { LyricWord(text: String($1), start: start + Double($0) * 0.4, end: start + Double($0) * 0.4 + 0.4) }, end: start + 5)
    }
    return FoundLyrics(lyrics: Lyrics(lines: lines)!, source: source, title: track.title, artist: track.artist, duration: 269, match: match)
}

@Test func 一家的许多副本压不过另外两家() {
    let lines = ["窗边的旧相机", "把每个雨天都收着", "巷口的脚踏车"]
    let copies = Array(repeating: wordSynced(lines, from: 12, source: "LRCLIB"), count: 5)
    let good = wordSynced(lines, from: 25, source: "网易云音乐")
    #expect(LyricsRanking.ordered(copies + [good, song(lines, from: 25.2, source: "QQ 音乐")], duration: 269).first == good)
}

@Test func 贴错了别的歌的歌词就算逐字也不用() {
    let lines = ["窗边的旧相机", "把每个雨天都收着", "巷口的脚踏车"]
    let wrong = wordSynced(["一把雨伞", "慢慢靠在墙角边", "谁也没拿"], from: 20, source: "网易云音乐")
    let good = song(lines, from: 25, source: "LRCLIB")
    let other = song(lines, from: 28, match: 0.85, source: "网易云音乐")
    #expect(LyricsRanking.ordered([wrong, good, other], duration: 269).first == good)
}

@Test func 断句不同的同一份歌词不算对不上() {
    let first = ["Paper boats are drifting slowly now", "Wait, the lamps are glowing", "Tonight the rain is stopping"]
    let second = ["down to the river bend", "on the bridge where the ferry comes in", "and someone is humming a tune"]
    let split = zip(first, second).flatMap { [$0, $1] }
    // 每句 10 秒，正好是分开写时的两句。
    let merged = zip(first, second).enumerated().compactMap { index, pair in
        let start = 20 + Double(index) * 10
        return LyricLine(words: [LyricWord(text: pair.0 + " ", start: start, end: start + 5), LyricWord(text: pair.1, start: start + 5, end: start + 10)], end: start + 10)
    }
    let good = FoundLyrics(lyrics: Lyrics(lines: merged)!, source: "网易云音乐", title: track.title, artist: track.artist, duration: 269, match: 1)
    let others = [song(split, from: 20, source: "LRCLIB"), song(split, from: 20, source: "QQ 音乐")]
    #expect(LyricsRanking.ordered(others + [good], duration: 269).first?.source == "网易云音乐")
}

@Test func 手动搜索按时长接近的先后列出且只留一份() async throws {
    @Sendable func other(_ text: String, _ duration: Double) -> FoundLyrics {
        FoundLyrics(lyrics: Lyrics(lines: [LyricLine(text: text, start: 1)])!, source: "测试", title: "晴天", artist: "", duration: duration, match: 0)
    }
    let library = try Sandbox().library(FakeSource { [other("远", 100), other("近", 260), other("近", 260), found("对")] })
    var results: [FoundLyrics] = []
    for try await list in library.search(query) { results = list }
    #expect(results.map { $0.lyrics.lines[0].text } == ["对", "近", "远"])
}
