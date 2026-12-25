import AppKit
import LyricsCore
import LyricsOverlay
import LyricsSources
import NowPlaying
import Observation
import os

/// 把播放状态、歌词和显示连起来。各个窗口读这里的状态，自己不碰播放器和歌词库。
@MainActor
@Observable
final class LyricsController {
    enum Status: Equatable {
        case idle, searching, notFound, instrumental, hidden, offline, adapterFailed
        case showing(source: String, isWordSynced: Bool)
    }

    private(set) var track: Track?
    private(set) var status: Status = .idle
    /// 正在播放的应用。
    private(set) var player: String?
    /// 正在唱第几句，对应 `lyrics`。
    private(set) var currentLine: Int?
    /// 播放位置，不含提前量。拖动碟片时停在手指的位置。
    private(set) var clock = PlaybackClock(position: 0, hostTime: 0, rate: 0)
    private(set) var query: TrackQuery?
    /// 播放器自己交给系统的开关。
    private var systemControls = PlaybackControls()
    /// 用脚本问到的 Spotify 的随机和循环，没问到或用户不允许时为空。
    private var spotifyModes: PlaybackControls?
    /// 主面板开着，要显示随机和循环。
    @ObservationIgnored var wantsModes = false { didSet { if wantsModes { updateSpotifyModes() } } }
    @ObservationIgnored private var spotifyRequest: Task<Void, Never>?
    let library: LyricsLibrary
    let artwork: ArtworkLoader

    private let settings: SettingsStore
    private let nowPlaying: NowPlayingStream
    private let render: (LyricsFrame) -> Void
    @ObservationIgnored private var tracker = PlaybackTracker()
    @ObservationIgnored private var converter: ChineseConverter?
    @ObservationIgnored private var lastReport: PlaybackReport?
    @ObservationIgnored private var scrubPosition: TimeInterval?
    @ObservationIgnored private var pendingSeek: Task<Void, Never>?
    /// 跳转发出后等播放器答复。
    @ObservationIgnored private var seekFallback: Task<Void, Never>?
    /// 查到的原样歌词。`lyrics` 是过滤和简繁转换之后、真正拿来显示的。
    private(set) var found: FoundLyrics?
    private(set) var lyrics: Lyrics?
    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var calibration: Task<Void, Never>?
    /// 用户不允许控制 Spotify，这次运行不再问。
    @ObservationIgnored private var cannotAskSpotify = false
    @ObservationIgnored private var notice: Task<Void, Never>?
    @ObservationIgnored private var isNoticeVisible = false
    @ObservationIgnored private var activity: (any NSObjectProtocol)?
    private let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
    private let log = Logger(subsystem: "Seedee", category: "Sync")

    init(
        library: LyricsLibrary, nowPlaying: NowPlayingStream, settings: SettingsStore,
        render: @escaping (LyricsFrame) -> Void
    ) {
        self.library = library
        self.settings = settings
        self.nowPlaying = nowPlaying
        self.render = render
        artwork = ArtworkLoader { await nowPlaying.artwork() }
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        timer.activate()
        nowPlaying.onReport = { [weak self] in self?.receive($0) }
        nowPlaying.onControls = { [weak self] in
            if let self, systemControls != $0 { systemControls = $0 }
        }
        nowPlaying.onFailure = { [weak self] in
            self?.receive(nil)
            self?.status = .adapterFailed
        }
        nowPlaying.wanted = settings.value.player
        artwork.onAccentChange = { [weak self] in self?.refresh() }
        nowPlaying.start()
        loadConverter()
    }

    func stop() { nowPlaying.stop() }

    func settingsChanged(from old: Settings, to new: Settings) {
        if old.chinese != new.chinese { loadConverter() }
        if old.hidesCredits != new.hidesCredits || old.filterRules != new.filterRules { show(found) }
        if old.player != new.player { nowPlaying.wanted = new.player }
        if old.lyricsFolder != new.lyricsFolder {
            Task {
                await library.setUserDirectory(new.userDirectory)
                if let query { startSearch(query) }
            }
        }
        if old.readsLyricsBesideAudio != new.readsLyricsBesideAudio, let query { startSearch(query) }
        refresh()
    }

    /// 词典有五万多条，在后台读，读完再换上。
    private func loadConverter() {
        let choice = settings.value.chinese
        guard let direction = ChineseConverter.Direction(rawValue: choice.rawValue),
              let directory = Bundle.main.url(forResource: "OpenCC", withExtension: nil) else {
            converter = nil
            show(found)
            return refresh()
        }
        Task {
            let loaded = await Task.detached { try? ChineseConverter(direction, directory: directory) }.value
            guard settings.value.chinese == choice else { return }
            converter = loaded
            show(found)
            refresh()
        }
    }

    /// 跳到第几句。
    func seek(toLine index: Int) {
        guard let lyrics, lyrics.lines.indices.contains(index) else { return }
        seek(to: lyrics.lines[index].start - offset - settings.value.globalOffset)
    }

    /// 听到这个字时点了它，算出这首歌的提前量。
    func align(to start: TimeInterval, tappedAt hostTime: TimeInterval) {
        offset = playhead.lead(hearing: start, tappedAt: hostTime) - settings.value.globalOffset
    }

    // MARK: 控制播放

    func send(_ command: NowPlayingStream.Command) {
        if command == .previous { tracker.expectRestart() }
        nowPlaying.send(command)
    }

    /// 现在能怎么控制播放器。
    var controls: PlaybackControls {
        guard player == SpotifyApp.bundleID, systemControls.isReachable else { return systemControls }
        return spotifyModes ?? systemControls
    }

    func toggleShuffle() {
        guard let shuffles = controls.shuffles else { return }
        guard player == SpotifyApp.bundleID else { return nowPlaying.send(.advanceShuffle) }
        spotifyModes?.shuffles = !shuffles
        updateSpotifyModes(toggling: .shuffling)
    }

    /// 循环换到下一档。
    func advanceLoop() {
        guard let loop = controls.loop else { return }
        guard player == SpotifyApp.bundleID else { return nowPlaying.send(.advanceLoop) }
        spotifyModes?.loop = loop == .off ? .all : .off
        updateSpotifyModes(toggling: .repeating)
    }

    /// Spotify 改了随机和循环不会通知，所以打开面板时、它开始播放时各问一次。
    private func updateSpotifyModes(toggling toggled: SpotifyApp.Switch? = nil) {
        guard player == SpotifyApp.bundleID else { return }
        spotifyRequest?.cancel()
        spotifyRequest = Task { [weak self] in
            var modes: PlaybackControls?
            do {
                modes = try await SpotifyApp.modes(toggling: toggled)
                // 能问到，说明用户后来允许了。
                self?.cannotAskSpotify = false
            } catch { self?.log.error("读不到 Spotify 的随机和循环：\(error)") }
            // 连按时只认最后一次读到的。
            if !Task.isCancelled, let self, spotifyModes != modes { spotifyModes = modes }
        }
    }

    /// 拖动中：只移动歌词，不打扰播放器。每次跳转都要起一个进程，跟不上手。
    func scrub(by seconds: TimeInterval) {
        guard track != nil, nowPlaying.canControl else { return }
        scrubPosition = clamped((scrubPosition ?? playhead.position(at: CACurrentMediaTime())) + seconds)
        refresh()
    }

    /// 松手，播放器这时才真正跳转。
    func endScrub() {
        guard let position = scrubPosition else { return }
        scrubPosition = nil
        seek(to: position)
    }

    /// 前进或后退几秒。连按时只跳最后一次。
    func skip(by seconds: TimeInterval) {
        guard track != nil else { return }
        seek(to: playhead.position(at: CACurrentMediaTime()) + seconds, after: .milliseconds(200))
    }

    private func seek(to position: TimeInterval, after delay: Duration = .zero) {
        guard nowPlaying.canControl else { return }
        calibration?.cancel()
        let position = clamped(position)
        let old = tracker.clock
        tracker.jump(to: position, at: CACurrentMediaTime())
        refresh()
        pendingSeek?.cancel()
        seekFallback?.cancel()
        pendingSeek = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            nowPlaying.seek(to: position)
            seekFallback = Task { [weak self] in
                // 有的内容不能跳转，播放器不会有任何答复，这时要退回真实的位置。
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, let self else { return }
                tracker.jump(to: old.position, at: old.hostTime)
                refresh()
            }
        }
    }

    private func cancelSeek() {
        scrubPosition = nil
        pendingSeek?.cancel()
        seekFallback?.cancel()
    }

    private func clamped(_ position: TimeInterval) -> TimeInterval {
        max(0, min(position, (query?.duration ?? .infinity) - 0.2))
    }

    private var playhead: PlaybackClock {
        guard let scrubPosition else { return tracker.clock }
        var clock = PlaybackClock(position: scrubPosition, hostTime: CACurrentMediaTime(), rate: 0)
        // 停在手指下，但不是暂停，歌词不能收起。
        clock.isBuffering = true
        return clock
    }

    // MARK: 每首歌的提前量

    /// 正值让歌词提前。不同来源的时间轴常有零点几秒的偏差，按歌记住。
    var offset: TimeInterval {
        get { storedOffset }
        set {
            guard let offsetKey else { return }
            storedOffset = (min(max(newValue, -Self.maximumOffset), Self.maximumOffset) * 100).rounded() / 100
            UserDefaults.standard.set(storedOffset == 0 ? nil : storedOffset, forKey: offsetKey)
            refresh()
        }
    }

    static let maximumOffset = 5.0
    private var storedOffset = 0.0

    private var offsetKey: String? { track.map { "offset|\($0.title)|\($0.artist)|\($0.album)" } }

    // MARK: 播放状态

    private func receive(_ report: PlaybackReport?) {
        let previousReport = lastReport
        lastReport = report
        if player != report?.player {
            player = report?.player
            spotifyModes = nil
            if wantsModes { updateSpotifyModes() }
        }
        guard let report else {
            calibration?.cancel()
            track = nil
            storedOffset = 0
            cancelSeek()
            artwork.trackChanged(to: nil)
            query = nil
            show(nil)
            search?.cancel()
            tracker = PlaybackTracker()
            keepTimersPrecise(false)
            status = .idle
            return refresh()
        }
        if report.elapsed != previousReport?.elapsed { seekFallback?.cancel() }
        let predicted = tracker.clock.position(at: report.receivedHostTime)
        tracker.ingest(report)
        log.debug("""
        report playing=\(report.isPlaying) rate=\(report.rate ?? -1) elapsed=\(report.elapsed ?? -1, format: .fixed(precision: 3)) \
        correction=\(self.tracker.clock.position(at: report.receivedHostTime) - predicted, format: .fixed(precision: 3))
        """)
        keepTimersPrecise(report.isPlaying)
        let jumped = abs(tracker.clock.position(at: report.receivedHostTime) - predicted) > 1.5
        if report.player == SpotifyApp.bundleID, report.isPlaying, jumped || report.track != track {
            calibrateWithSpotify(after: report.track == track ? .milliseconds(400) : .seconds(2))
        }
        if report.track != track {
            track = report.track
            storedOffset = offsetKey.map { UserDefaults.standard.double(forKey: $0) } ?? 0
            cancelSeek()
            artwork.trackChanged(to: report.track)
            show(nil)
        }
        // 时长常常比歌名晚到，它决定匹配哪个版本，所以变了要重新找。
        let query = TrackQuery(track: report.track, duration: report.duration?.rounded())
        if query != self.query {
            self.query = query
            startSearch(query)
        }
        refresh()
    }

    /// 换歌或进度突变后，问一次 Spotify 真正放到哪了。
    /// 流程和等待时间参考 Lyrimuse（GPL-3.0），来源见 SpotifyApp.swift。
    private func calibrateWithSpotify(after delay: Duration) {
        calibration?.cancel()
        guard !cannotAskSpotify else { return }
        calibration = Task { [weak self] in
            try? await Task.sleep(for: delay)
            // 第一次可能正赶上缓冲，再给一次机会。
            for _ in 0..<2 {
                guard !Task.isCancelled else { return }
                do {
                    if let reading = try await SpotifyApp.position() {
                        guard !Task.isCancelled, let self, reading.title == track?.title else { return }
                        tracker.calibrate(to: reading.position, at: reading.hostTime)
                        return refresh()
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.cannotAskSpotify = true
                    self?.log.error("读不到 Spotify 的进度，改用系统给的：\(error)")
                    return
                }
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
    }

    private func startSearch(_ query: TrackQuery, ignoringCache: Bool = false) {
        search?.cancel()
        notice?.cancel()
        isNoticeVisible = false
        guard !query.track.artist.isEmpty else {
            // 有的播放器先报歌名，歌手晚一步到，那时会重新查找。
            // 一直只有标题的多半是网页视频，找到的几乎都是错的。
            show(nil)
            status = .searching
            search = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.2))
                guard !Task.isCancelled else { return }
                self?.status = .notFound
                self?.refresh()
            }
            return
        }
        if lyrics == nil { status = .searching }
        let readsBeside = settings.value.readsLyricsBesideAudio && player == MusicApp.bundleID
        search = Task { [weak self, library] in
            // 连续切歌时不为每一首都发请求，也等时长到齐。
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let audioFile = readsBeside ? await MusicApp.currentAudioFile() : nil
            for delay in [3, 10, 30, 60, nil] {
                guard !Task.isCancelled else { return }
                do {
                    let answer = try await library.lyrics(for: query, audioFile: audioFile, ignoringCache: ignoringCache)
                    if !Task.isCancelled { self?.finishSearch(answer) }
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.status = .offline
                    self?.log.error("查找歌词失败：\(error)")
                    guard let delay else { return }
                    try? await Task.sleep(for: .seconds(delay))
                }
            }
        }
    }

    private func finishSearch(_ answer: LyricsAnswer) {
        switch answer {
        case .found(let found):
            show(found)
            if settings.value.writesToMusic { Task { try? await writeToMusic() } }
        case .instrumental:
            show(nil)
            status = .instrumental
        case .hidden:
            show(nil)
            status = .hidden
        case .notFound:
            show(nil)
            status = .notFound
            isNoticeVisible = true
            notice = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                self?.isNoticeVisible = false
                self?.refresh()
            }
        }
        refresh()
    }

    private func show(_ found: FoundLyrics?) {
        self.found = found
        lyrics = nil
        guard let found, let track else { return }
        let filter = LyricsFilter(track: track, rules: settings.value.filterRules)
        lyrics = settings.value.hidesCredits ? filter(found.lyrics) : found.lyrics
        if let converter { lyrics = lyrics.map(converter.convert) }
        // 过滤后一句不剩，说明只有制作人员名单。
        status = lyrics == nil ? .notFound : .showing(source: found.sourceName, isWordSynced: found.lyrics.isWordSynced)
    }

    // MARK: 用户的决定

    /// 这份不对，换下一份。没有别的候选时就不显示。
    func tryAnother() {
        guard let found else { return }
        decide { try await $0.reject(found, for: $1) }
    }

    func choose(_ lyrics: FoundLyrics) { decide { try await $0.choose(lyrics, for: $1) } }
    func hideTrack() {
        decide { try await $0.hide($1) }
        clearWrittenLyrics()
    }
    func hideAlbum() {
        decide { try await $0.hideAlbum(of: $1) }
        clearWrittenLyrics()
    }
    /// 自动写进 Apple Music 的歌词既然不对，也一并清掉。
    private func clearWrittenLyrics() {
        guard settings.value.writesToMusic, canWriteToMusic, let track, let text = textForMusic else { return }
        Task { try? await MusicApp.clear(text, fromTrackNamed: track.title) }
    }
    /// 忘掉对这首歌的选择，重新自动查找。
    func reset() { decide(ignoringCache: true) { try await $0.reset($1) } }

    /// 用户拖进来的歌词文件。
    func importLyrics(_ text: String) -> Bool {
        guard let track, let lyrics = LyricsFormat.parseAny(text) else { return false }
        choose(FoundLyrics(lyrics: lyrics, source: "导入", title: track.title, artist: track.artist, match: 1))
        return true
    }

    var canWriteToMusic: Bool { player == MusicApp.bundleID && lyrics != nil }

    private var textForMusic: String? {
        lyrics?.lines.map { line in
            settings.value.writesTranslationToMusic ? [line.text, line.translation].compactMap(\.self).joined(separator: "\n") : line.text
        }.joined(separator: "\n")
    }

    func writeToMusic() async throws {
        guard canWriteToMusic, let track, let text = textForMusic else { return }
        try await MusicApp.write(text, toTrackNamed: track.title)
    }

    private func decide(
        ignoringCache: Bool = false, _ change: @escaping @Sendable (LyricsLibrary, Track) async throws -> Void
    ) {
        guard let query else { return }
        Task { [library, log] in
            do { try await change(library, query.track) } catch { log.error("保存对歌词的选择失败：\(error)") }
            // 保存期间可能已经切歌，新歌有自己的查找。
            if self.query == query { startSearch(query, ignoringCache: ignoringCache) }
        }
    }

    // MARK: 同步

    /// 没有前台窗口的应用会被 App Nap 推迟定时器，换行会晚几十毫秒。只在播放时要求准时。
    private func keepTimersPrecise(_ isPlaying: Bool) {
        if isPlaying, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "同步歌词")
        } else if !isPlaying, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    /// 重新计算此刻该显示什么，并把定时器定在下一次变化的时刻。两次变化之间没有任何工作。
    private func refresh() {
        timer.schedule(deadline: .distantFuture)
        let playhead = playhead
        if clock != playhead { clock = playhead }
        defer { if lyrics == nil, currentLine != nil { currentLine = nil } }
        var frame = LyricsFrame()
        guard let track else { return render(frame) }
        frame.track = track
        frame.lyrics = lyrics
        frame.lead = offset + settings.value.globalOffset
        frame.clock = playhead.shifted(by: frame.lead)
        frame.isShifted = offset != 0
        frame.accent = settings.value.overlay.followsArtwork ? artwork.accent : nil
        guard let lyrics else {
            switch status {
            case .searching: frame.content = .searching
            case .notFound: frame.content = .notFound(isNew: isNoticeVisible)
            default: break
            }
            return render(frame)
        }

        let clock = frame.clock
        let now = CACurrentMediaTime()
        // 定时器可能早到不足一毫秒，加一点余量，避免在边界前空转一次。
        let position = clock.position(at: now) + 0.001
        let cursor = lyrics.cursor(at: position)
        var until = cursor.until
        if currentLine != cursor.current { currentLine = cursor.current }

        let titleEnd = min(5, lyrics.lines[0].start - 1)
        if position < titleEnd {
            until = titleEnd
            frame.content = .title
            render(frame)
        } else {
            frame.content = .lyrics(cursor)
            render(frame)
            log.debug("""
            line=\(cursor.current ?? -1) start=\(cursor.current.map { lyrics.lines[$0].start } ?? -1, format: .fixed(precision: 3)) \
            position=\(position, format: .fixed(precision: 3)) wall=\(Date().timeIntervalSince1970, format: .fixed(precision: 4)) \
            rate=\(clock.rate)
            """)
        }
        if let until, let host = clock.hostTime(at: until) {
            timer.schedule(deadline: .now() + max(0, host - now), leeway: .milliseconds(1))
        }
    }
}

extension LyricsController {
    var statusText: String? {
        switch status {
        case .idle: nil
        case .searching: String(localized: "正在查找歌词…")
        case .notFound: String(localized: "没有找到歌词")
        case .instrumental: String(localized: "纯音乐，没有歌词")
        case .hidden: String(localized: "已设为不显示歌词")
        case .offline: String(localized: "连接歌词服务失败，稍后自动重试")
        case .adapterFailed: String(localized: "无法读取系统播放信息")
        case .showing(let source, true): String(localized: "逐字歌词，来自 \(source)")
        case .showing(let source, false): String(localized: "逐行歌词，来自 \(source)")
        }
    }
}

extension FoundLyrics {
    /// `source` 会存盘，所以显示时才翻译。
    var sourceName: String {
        switch source {
        case "导入": String(localized: "导入的文件")
        case "本地文件": String(localized: "本地文件")
        case "网易云音乐": String(localized: "网易云音乐")
        case "QQ 音乐": String(localized: "QQ 音乐")
        default: source
        }
    }
}
