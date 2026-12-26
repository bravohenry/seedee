import AppKit
import LyricsCore
import os

/// 系统此刻给出的封面，连同它属于哪首歌。
public struct NowPlayingArtwork: Sendable {
    public var track: Track
    /// 原始图片文件。播放器没有提供时为空。
    public var data: Data?

    public init(track: Track, data: Data?) { (self.track, self.data) = (track, data) }
}

/// 能怎么控制正在跟的应用。
public struct PlaybackControls: Equatable, Sendable {
    public enum Loop: Sendable { case off, all, one }

    /// 控制命令到得了它。
    public var isReachable: Bool
    /// 随机和循环现在的样子，nil 是它没有把这个开关交给系统。
    public var shuffles: Bool?
    public var loop: Loop?

    public init(isReachable: Bool = true, shuffles: Bool? = nil, loop: Loop? = nil) {
        (self.isReachable, self.shuffles, self.loop) = (isReachable, shuffles, loop)
    }
}

/// 系统"正在播放"的实时状态。
///
/// macOS 15.4 起 mediaremoted 只回答 Apple 签名的进程，普通应用拿到的永远是空。
/// 这里让系统自带的 /usr/bin/perl 加载 Vendor/mediaremote-adapter，从它的标准输出读 JSON。
/// 这是私有接口上的变通办法，Apple 随时可能堵上，所以失败要能被看见（`onFailure`）。
@MainActor
public final class NowPlayingStream {
    /// nil 表示没有应用在播放。
    public var onReport: ((PlaybackReport?) -> Void)?
    /// 适配器连续启动失败。恢复后会再次收到 `onReport`。
    public var onFailure: (() -> Void)?
    public var onControls: ((PlaybackControls) -> Void)?
    /// 只跟这个应用，空的跟随系统。它没被系统选中时（比如浏览器在放视频），改为定时单独读它。
    public var wanted = "" { didSet { if wanted != oldValue { deliver() } } }
    /// 控制命令只会发给系统选中的应用，跟着别的应用时不能发，免得误控浏览器。
    public var canControl: Bool { poll == nil }

    /// 系统选中的应用最近一次的状态。
    private var elected: PlaybackReport?
    private var electedControls = PlaybackControls()
    private var poll: Task<Void, Never>?
    private let script: URL
    private let framework: URL
    private var process: Process?
    private var reader: Task<Void, Never>?
    private var pendingClear: Task<Void, Never>?
    private var recheck: Task<Void, Never>?
    private var quickExits = 0
    private var wakeObserver: (any NSObjectProtocol)?
    private let log = Logger(subsystem: "Seedee", category: "NowPlaying")

    public init(script: URL, framework: URL) {
        self.script = script
        self.framework = framework
    }

    public func start() {
        launch()
        // 睡眠期间的通知会丢，醒来后重连以拿到最新快照。
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stop()
                self?.launch()
            }
        }
    }

    public func stop() {
        reader?.cancel()
        reader = nil
        poll?.cancel()
        poll = nil
        recheck?.cancel()
        process?.terminate()
        process = nil
    }

    /// 数值是 MediaRemote 的命令编号。
    /// 随机和循环由播放器自己换到下一档，不用知道它有哪几档。
    public enum Command: Int, Sendable { case togglePlayback = 2, next = 4, previous = 5, advanceShuffle = 6, advanceLoop = 7 }

    /// 控制正在播放的应用。播放器会随后上报新状态。
    public func send(_ command: Command) {
        if canControl { run("send", String(command.rawValue)) }
    }

    /// 让正在播放的应用跳到这个位置。播放器会随后上报新进度。
    public func seek(to position: TimeInterval) {
        if canControl { run("seek", String(Int(max(0, position) * 1_000_000))) }
    }

    private func run(_ arguments: String...) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/perl")
        process.arguments = [script.path, framework.path] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { log.error("控制播放器失败：\(error)") }
    }

    /// 单独读一次封面。放在 `stream` 里的话，每次更新都会重发整张图。
    public func artwork() async -> NowPlayingArtwork? {
        struct Snapshot: Decodable { var title, artist, album: String?; var artworkData: Data? }
        let snapshot = if canControl {
            await get(Snapshot.self)
        } else {
            await get([Snapshot].self, "--bundle-id=\(wanted)")?.first
        }
        guard let snapshot, let title = snapshot.title else { return nil }
        return NowPlayingArtwork(
            track: Track(title: title, artist: snapshot.artist ?? "", album: snapshot.album ?? ""), data: snapshot.artworkData)
    }

    private func get<Answer: Decodable & Sendable>(_: Answer.Type, _ options: String...) async -> Answer? {
        let arguments = [script.path, framework.path, "get"] + options
        return await Task.detached {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(filePath: "/usr/bin/perl")
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            // 适配器自己最多等 2 秒，不会一直卡在这里。
            guard (try? process.run()) != nil else { return nil }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return try? JSONDecoder().decode(Answer.self, from: data)
        }.value
    }

    /// 系统选中的就是要跟的应用时直接转交，否则每 2 秒单独读一次要跟的那个。
    private func deliver() {
        poll?.cancel()
        poll = nil
        defer { onControls?(canControl ? electedControls : PlaybackControls(isReachable: false)) }
        // 系统一个都没选，要跟的应用也就没有登记。
        guard !wanted.isEmpty, let elected, elected.player != wanted else {
            onReport?(elected)
            return
        }
        poll = Task { [weak self, wanted] in
            var last: Payload?
            var isFirst = true
            while !Task.isCancelled {
                // 应用没开着就不用起进程去读。
                let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: wanted).isEmpty
                let answer = isRunning
                    ? await self?.get([Payload].self, "--bundle-id=\(wanted)", "--micros", "--no-artwork") : []
                guard !Task.isCancelled, let self else { return }
                // 偶尔一次没读到，不能当成停止播放。
                if let answer {
                    let payload = answer.first { $0.title?.isEmpty == false }
                    if isFirst || payload != last { onReport?(payload?.report) }
                    (last, isFirst) = (payload, false)
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func launch() {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/perl")
        process.arguments = [script.path, framework.path, "stream", "--no-diff", "--micros", "--no-artwork"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let started = ContinuousClock.now
        do {
            try process.run()
        } catch {
            log.error("适配器启动失败：\(error)")
            onFailure?()
            return
        }
        self.process = process

        reader = Task { [weak self] in
            do {
                for try await line in output.fileHandleForReading.bytes.lines { self?.receive(line) }
            } catch {}
            guard !Task.isCancelled else { return }
            await self?.relaunch(afterRunning: ContinuousClock.now - started)
        }
    }

    private func relaunch(afterRunning duration: Duration) async {
        quickExits = duration < .seconds(10) ? quickExits + 1 : 1
        log.error("适配器退出，第 \(self.quickExits) 次重启")
        if quickExits >= 3 { onFailure?() }
        try? await Task.sleep(for: .seconds(min(60, 1 << min(quickExits, 6))))
        guard !Task.isCancelled else { return }
        launch()
    }

    private struct Payload: Decodable, Equatable, Sendable {
        var bundleIdentifier: String?
        var parentApplicationBundleIdentifier: String?
        var title: String?
        var artist: String?
        var album: String?
        var playing: Bool?
        var playbackRate: Double?
        var durationMicros: Double?
        var elapsedTimeMicros: Double?
        var timestampEpochMicros: Double?
        var supportedCommands: Commands?

        var controls: PlaybackControls { PlaybackControls(shuffles: supportedCommands?.shuffles, loop: supportedCommands?.loop) }

        /// 此刻收到的状态。
        var report: PlaybackReport {
            PlaybackReport(
                track: Track(title: title ?? "", artist: artist ?? "", album: album ?? ""),
                duration: durationMicros.map { $0 / 1e6 },
                isPlaying: playing ?? false,
                rate: playbackRate,
                elapsed: elapsedTimeMicros.map { $0 / 1e6 },
                timestamp: timestampEpochMicros.map { $0 / 1e6 },
                receivedAt: Date().timeIntervalSince1970,
                receivedHostTime: CACurrentMediaTime(),
                // 网页播放器上报的是辅助进程，父应用才是用户认识的那个。
                player: parentApplicationBundleIdentifier ?? bundleIdentifier
            ).normalized
        }
    }

    /// 应用交给系统的开关，连同此刻的档位。读不懂就当没有，不影响其余的状态。
    private struct Commands: Decodable, Equatable, Sendable {
        var shuffles: Bool?
        var loop: PlaybackControls.Loop?

        private struct Command: Decodable {
            struct Options: Decodable { var kMRMediaRemoteCommandInfoShuffleMode, kMRMediaRemoteCommandInfoRepeatMode: Int? }
            var id: Int
            var enabled: Bool?
            var options: Options?
        }

        init(from decoder: any Decoder) throws {
            guard let commands = try? [Command](from: decoder) else { return }
            func options(_ command: NowPlayingStream.Command) -> Command.Options? {
                commands.first { $0.id == command.rawValue && $0.enabled == true }?.options
            }
            // 1 是关；2 是按专辑随机，3 是按歌曲随机。
            shuffles = options(.advanceShuffle)?.kMRMediaRemoteCommandInfoShuffleMode.map { $0 != 1 }
            loop = switch options(.advanceLoop)?.kMRMediaRemoteCommandInfoRepeatMode {
            case 1: .off
            case 2: .one
            case 3: .all
            default: nil
            }
        }
    }

    private struct Message: Decodable { var payload: Payload }

    private func receive(_ line: String) {
        guard let payload = try? JSONDecoder().decode(Message.self, from: Data(line.utf8)).payload else {
            log.error("无法解析适配器输出：\(line.prefix(200), privacy: .public)")
            return
        }
        take(payload)
    }

    private func take(_ payload: Payload) {
        pendingClear?.cancel()
        recheck?.cancel()
        guard payload.title?.isEmpty == false else {
            // 适配器每次启动、播放器切换时都会先发一个空状态，稍等再当真，避免歌词闪断。
            pendingClear = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, let self else { return }
                elected = nil
                electedControls = PlaybackControls()
                if poll == nil { deliver() }
            }
            return
        }
        let wasFollowing = poll != nil
        elected = payload.report
        electedControls = payload.controls
        // 已经在单独读要跟的应用，别的应用有动静不用重来。
        if !wasFollowing || elected?.player == wanted { deliver() }
        if let playing = payload.playing, let rate = payload.playbackRate, playing != (rate != 0) { confirm(playing) }
    }

    /// 是否在播和速度对不上。“播放中、速度 0”多半是在缓冲，但系统有时漏发暂停或继续的通知，
    /// 只改了速度，之后也不更正。直接问一次就知道是哪种。
    private func confirm(_ playing: Bool) {
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            let answer = await self?.get(Payload.self, "--micros", "--no-artwork")
            guard !Task.isCancelled, let answer, let actual = answer.playing, actual != playing else { return }
            self?.take(answer)
        }
    }
}
