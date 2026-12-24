import Foundation

/// 播放位置与系统单调时钟（`CACurrentMediaTime()`）之间的换算。
/// 显示层拿它把歌词时间直接换成动画的开始时刻，不需要逐帧询问播放器。
public struct PlaybackClock: Hashable, Sendable {
    public var position: TimeInterval
    public var hostTime: TimeInterval
    /// 暂停或缓冲时为 0。
    public var rate: Double
    /// 播放器说在播放，但还没出声，进度停着。
    public var isBuffering = false
    public var isPaused: Bool { rate == 0 && !isBuffering }

    public init(position: TimeInterval, hostTime: TimeInterval, rate: Double) {
        self.position = position
        self.hostTime = hostTime
        self.rate = rate
    }

    public func position(at host: TimeInterval) -> TimeInterval {
        position + (host - hostTime) * rate
    }

    public func hostTime(at target: TimeInterval) -> TimeInterval? {
        rate > 0 ? hostTime + (target - position) / rate : nil
    }

    /// 正值让歌词提前出现。
    public func shifted(by offset: TimeInterval) -> PlaybackClock {
        var clock = self
        clock.position += offset
        return clock
    }

    /// 从听到一个字，到手按下去，大约要这么久。
    static let reaction: TimeInterval = 0.18

    /// 听到 `start` 处的字，在 `host` 时刻按了一下。歌词要提前多少，才和听到的对得上。
    public func lead(hearing start: TimeInterval, tappedAt host: TimeInterval) -> TimeInterval {
        start + Self.reaction - position(at: host)
    }
}

public struct Track: Hashable, Codable, Sendable {
    public var title: String
    public var artist: String
    public var album: String

    public init(title: String, artist: String, album: String = "") {
        self.title = title
        self.artist = artist
        self.album = album
    }
}

/// 播放器发布的一次状态。`elapsed` 是在 `timestamp` 那一刻测得的，不是收到时的进度。
public struct PlaybackReport: Hashable, Sendable {
    public var track: Track
    public var duration: TimeInterval?
    public var isPlaying: Bool
    public var rate: Double?
    public var elapsed: TimeInterval?
    /// 墙上时钟，Unix 秒。
    public var timestamp: TimeInterval?
    public var receivedAt: TimeInterval
    /// `receivedAt` 的单调时钟读数。
    public var receivedHostTime: TimeInterval
    /// 播放器的 bundle ID。
    public var player: String?

    public init(
        track: Track, duration: TimeInterval? = nil, isPlaying: Bool, rate: Double? = nil,
        elapsed: TimeInterval?, timestamp: TimeInterval?, receivedAt: TimeInterval, receivedHostTime: TimeInterval,
        player: String? = nil
    ) {
        self.track = track
        self.duration = duration
        self.isPlaying = isPlaying
        self.rate = rate
        self.elapsed = elapsed
        self.timestamp = timestamp
        self.receivedAt = receivedAt
        self.receivedHostTime = receivedHostTime
        self.player = player
    }
}

/// 把播放器零散、有时过期、有时只精确到整秒的状态，变成一个连续的播放时钟。
public struct PlaybackTracker: Sendable {
    public private(set) var clock = PlaybackClock(position: 0, hostTime: 0, rate: 0)
    private var last: PlaybackReport?
    /// 最近一次采信的测量，用来认出重复上报。跳转之后作废。
    private var anchor: PlaybackReport?
    private var wholeSecondRun = 0
    private var wholeSeconds = WholeSecondCorrection()

    /// 小于它的差异是测量噪声，忽略可以避免逐字动画抖动。
    static let noise: TimeInterval = 0.03
    /// 开播后重报 0 秒，两次之间不超过这么久。隔得更久的是用户按了“上一首”回到开头。
    static let startRepeatGap: TimeInterval = 2.2

    public init() {}

    /// 用户刚跳到这里，播放器还没来得及上报。
    public mutating func jump(to position: TimeInterval, at hostTime: TimeInterval) {
        (clock.position, clock.hostTime) = (position, hostTime)
        expectRestart()
    }

    /// 用户按了“上一首”，同一首歌接下来再报 0 秒是真的回到了开头。
    public mutating func expectRestart() {
        anchor = nil
        wholeSeconds = WholeSecondCorrection()
    }

    /// 直接问播放器得到的准确进度。
    public mutating func calibrate(to position: TimeInterval, at hostTime: TimeInterval) {
        guard clock.rate > 0, abs(position - clock.position(at: hostTime)) > 0.1 else { return }
        (clock.position, clock.hostTime) = (position, hostTime)
    }

    public mutating func ingest(_ report: PlaybackReport) {
        let previous = last
        last = report
        let quirks = PlayerQuirks(for: report.player)
        let now = report.receivedHostTime
        // 没有上报速率就当作正常播放。明确上报 0 是在缓冲，这时往前推算歌词会抢跑。
        let rate = report.isPlaying ? max(0, report.rate ?? 1) : 0
        defer { clock.isBuffering = report.isPlaying && rate == 0 }
        let isSameTrack = previous.map { report.track.isSameSong(as: $0.track) } ?? false
        let isNewMeasurement = report.elapsed != nil
            && (report.elapsed != previous?.elapsed || report.timestamp != previous?.timestamp)
        if !isSameTrack {
            expectRestart()
            wholeSecondRun = 0
        }

        guard isNewMeasurement, let elapsed = report.elapsed else {
            // 播放器只改了播放状态，进度还是旧的：从我们自己的位置继续，
            // 否则暂停的时长会被算进进度。换了歌却带着上一首的进度时，从头开始。
            let position = isSameTrack ? clock.position(at: now) : 0
            if !isSameTrack || clock.rate != rate {
                clock = PlaybackClock(position: position, hostTime: now, rate: rate)
                wholeSeconds = WholeSecondCorrection(isGuess: rate > 0)
            }
            return
        }
        if clock.rate > 0, clock.rate == rate, isRepeat(report, quirks.repeats) {
            anchor?.timestamp = report.timestamp
            return
        }
        anchor = report

        // Music 拖动后会给出十几毫秒之后才开始播放的时间戳，所以允许略为负数。
        let age = max(-0.1, report.receivedAt - (report.timestamp ?? report.receivedAt))
        let reported = elapsed + age * rate
        let predicted = clock.position(at: now)

        if elapsed != elapsed.rounded() {
            wholeSecondRun = 0
        } else if elapsed > 0, isSameTrack, abs(reported - predicted) < WholeSecondCorrection.seekThreshold {
            // 只数正常播放中的整秒读数。用户恰好拖到整秒不说明播放器不精确。
            wholeSecondRun += 1
        }

        var position = reported
        if isSameTrack {
            if elapsed == elapsed.rounded(), quirks.reportsWholeSeconds || wholeSecondRun >= 3 {
                // 刚继续播放时，时钟还停在暂停的位置，补上从继续到收到消息的这一小段。
                let expected = clock.rate == 0 ? predicted + age * rate : predicted
                position = expected + wholeSeconds.shift(for: reported - expected)
            } else if abs(reported - predicted) < Self.noise {
                position = predicted
            }
        }
        if position != predicted || rate != clock.rate {
            clock = PlaybackClock(position: position, hostTime: now, rate: rate)
        }
    }

    /// 进度和上次采信的一模一样，只是换了时刻：播放器没有重新测量，不能当成跳回去了。
    ///
    /// 识别办法参考 Lyrimuse 的 `isStaleAnchorRepublish`（GPL-3.0，github.com/Yudaotor/lyrimuse，
    /// 提交 aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb，作者 Yudaotor、Sowevo、wutongyuonce），
    /// 改成按相邻两份的间隔判断，2026-12-24 为 Seedee 改写。
    private func isRepeat(_ report: PlaybackReport, _ repeats: PlayerQuirks.Repeats) -> Bool {
        guard repeats != .never, let anchor, anchor.elapsed == report.elapsed,
              let old = anchor.timestamp, let new = report.timestamp, new > old else { return false }
        if report.elapsed == 0 { return new - old <= Self.startRepeatGap }
        // 已经放完一遍的，是单曲循环又到了这里。
        let isFinished = report.duration.map { clock.position(at: report.receivedHostTime) > $0 + 1 } ?? false
        return repeats == .anything && !isFinished
    }
}
