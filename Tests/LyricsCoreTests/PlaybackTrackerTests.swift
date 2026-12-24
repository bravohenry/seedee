import Testing
@testable import LyricsCore

/// 模拟播放器：墙上时钟比单调时钟大 1_000_000 秒。
private func report(
    _ title: String = "A", playing: Bool = true, rate: Double? = 1,
    elapsed: Double?, measuredAt: Double?, receivedAt: Double, artist: String = "X", player: String? = nil
) -> PlaybackReport {
    PlaybackReport(
        track: Track(title: title, artist: artist), duration: 240, isPlaying: playing, rate: rate, elapsed: elapsed,
        timestamp: measuredAt.map { $0 + 1_000_000 }, receivedAt: receivedAt + 1_000_000, receivedHostTime: receivedAt,
        player: player).normalized
}

private func expectPosition(_ tracker: PlaybackTracker, at host: Double, _ expected: Double, within tolerance: Double = 0.001) {
    let position = tracker.clock.position(at: host)
    #expect(abs(position - expected) <= tolerance, "位置 \(position)，应为 \(expected)")
}

@Test func 进度按测量时刻推算而不是收到时刻() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 20.25, measuredAt: 100, receivedAt: 103))
    expectPosition(tracker, at: 105, 25.25)
}

@Test func 时间戳略晚于收到时刻时等到那一刻才开始() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 60, measuredAt: 100.016, receivedAt: 100))
    expectPosition(tracker, at: 101.016, 61)
}

@Test func 暂停再继续时不把暂停时长算进进度() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 10.5, measuredAt: 100, receivedAt: 100))
    // 只改播放状态，进度和时间戳都没更新。
    tracker.ingest(report(playing: false, elapsed: 10.5, measuredAt: 100, receivedAt: 104))
    expectPosition(tracker, at: 160, 14.5)
    tracker.ingest(report(elapsed: 10.5, measuredAt: 100, receivedAt: 160))
    expectPosition(tracker, at: 162, 16.5)
}

@Test func 拖动进度立即跟随() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 10.5, measuredAt: 100, receivedAt: 100))
    tracker.ingest(report(elapsed: 90, measuredAt: 105, receivedAt: 105.1))
    expectPosition(tracker, at: 106, 91)
    tracker.ingest(report(elapsed: 90.8, measuredAt: 106, receivedAt: 106)) // 往回 0.2 秒
    expectPosition(tracker, at: 106, 90.8)
}

@Test func 切歌时带着上一首的旧进度就从头开始() {
    var tracker = PlaybackTracker()
    tracker.ingest(report("A", elapsed: 180.2, measuredAt: 100, receivedAt: 100))
    tracker.ingest(report("B", elapsed: 180.2, measuredAt: 100, receivedAt: 130))
    expectPosition(tracker, at: 131, 1)
}

@Test func 毫秒级抖动不改变时钟() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 10.5, measuredAt: 100, receivedAt: 100))
    let clock = tracker.clock
    tracker.ingest(report(elapsed: 11.51, measuredAt: 101, receivedAt: 101))
    #expect(tracker.clock == clock)
}

@Test func 只报整秒的播放器会收敛到真实位置() {
    // 真实位置 = host - 99.37；播放器每 1.07 秒报一次向下取整的进度。
    var tracker = PlaybackTracker()
    for step in 0..<40 {
        let host = 100 + Double(step) * 1.07
        tracker.ingest(report(elapsed: (host - 99.37).rounded(.down), measuredAt: host, receivedAt: host))
    }
    expectPosition(tracker, at: 145, 145 - 99.37, within: 0.08)
}

@Test func 精确播放器跳到整秒时不多加半秒() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 10.5, measuredAt: 100, receivedAt: 100))
    for (index, target) in [60.0, 120, 30, 90, 150].enumerated() {
        let host = 105 + Double(index) * 5
        tracker.ingest(report(elapsed: target, measuredAt: host, receivedAt: host))
        expectPosition(tracker, at: host, target)
    }
}

@Test func 缓冲时停在原位且不算暂停() {
    var tracker = PlaybackTracker()
    tracker.ingest(report("A", elapsed: 180.2, measuredAt: 100, receivedAt: 100))
    tracker.ingest(report("B", rate: 0, elapsed: 0, measuredAt: 130, receivedAt: 130))
    expectPosition(tracker, at: 133, 0)
    #expect(!tracker.clock.shifted(by: 1).isPaused)
    // 缓冲中按了暂停。
    tracker.ingest(report("B", playing: false, rate: 0, elapsed: 0, measuredAt: 130, receivedAt: 133))
    #expect(tracker.clock.isPaused)
    tracker.ingest(report("B", elapsed: 0.1, measuredAt: 140, receivedAt: 140))
    expectPosition(tracker, at: 142, 2.1)
}

@Test func 没有上报速率时按正常速度播放() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(rate: nil, elapsed: 10.5, measuredAt: 100, receivedAt: 100))
    expectPosition(tracker, at: 102, 12.5)
}

@Test func 倍速播放() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(rate: 1.5, elapsed: 10.5, measuredAt: 100, receivedAt: 102))
    expectPosition(tracker, at: 104, 16.5)
    #expect(tracker.clock.hostTime(at: 16.5) == 104)
}

@Test func 点字对齐后听到的字正好唱到() {
    // 10 秒时播放到 60 秒，2.18 秒后按下，扣掉手慢的 0.18 秒，听到的是 62 秒处。歌词把这个字写在 61.5 秒。
    let clock = PlaybackClock(position: 60, hostTime: 10, rate: 1)
    let lead = clock.lead(hearing: 61.5, tappedAt: 12.18)
    #expect(abs(lead - -0.5) < 0.001)
    #expect(abs(clock.shifted(by: lead).position(at: 12) - 61.5) < 0.001)
}

// MARK: 各播放器的怪癖
//
// 整秒读数的几组样本取自 MxIris MusicPlayer 的 SystemMediaPositionTests.swift（MPL-2.0，提交 f00a7c2）；
// 10.477 和 2.4 秒两组取自 Lyrimuse 的 PlaybackPositionTests.swift 和 SpotifyPositionProbe.swift
// （GPL-3.0，提交 aec5407）。2026-12-24 为 Seedee 改写。

private let qq = "com.tencent.QQMusicMac", netease = "com.netease.163music", spotify = "com.spotify.client"

@Test func 少报一秒的读数不拖慢歌词() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 109, measuredAt: 109, receivedAt: 109, player: qq))
    tracker.ingest(report(elapsed: 117, measuredAt: 118, receivedAt: 118, player: qq))
    expectPosition(tracker, at: 120, 120)
}

@Test func 跳转后第一份就少报一秒时下一份纠正() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 0, measuredAt: 10, receivedAt: 10, player: qq))
    tracker.ingest(report(elapsed: 117, measuredAt: 118, receivedAt: 118, player: qq))
    tracker.ingest(report(elapsed: 120, measuredAt: 120, receivedAt: 120, player: qq))
    expectPosition(tracker, at: 121, 121)
}

@Test func 接连两份都慢一秒才往回挪() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 100, measuredAt: 100, receivedAt: 100, player: qq))
    tracker.ingest(report(elapsed: 109, measuredAt: 110, receivedAt: 110, player: qq))
    expectPosition(tracker, at: 111, 111)
    tracker.ingest(report(elapsed: 114, measuredAt: 115, receivedAt: 115, player: qq))
    expectPosition(tracker, at: 116, 115)
}

@Test func 开播时刻是猜的就采信下一份读数() {
    // 先报暂停在 0，再提前 0.64 秒说在播放，真正出声后才有新读数。
    var tracker = PlaybackTracker()
    tracker.ingest(report(playing: false, elapsed: 0, measuredAt: 10, receivedAt: 10, player: qq))
    tracker.ingest(report(elapsed: 0, measuredAt: 10, receivedAt: 11, player: qq))
    tracker.ingest(report(elapsed: 1, measuredAt: 12.64, receivedAt: 12.64, player: qq))
    expectPosition(tracker, at: 20, 20 - 11.64)
}

@Test func 整秒播放器暂停再继续不丢小数() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 0, measuredAt: 100, receivedAt: 100, player: netease))
    tracker.ingest(report(playing: false, elapsed: 14, measuredAt: 114.7, receivedAt: 114.7, player: netease))
    tracker.ingest(report(elapsed: 14, measuredAt: 130, receivedAt: 130.2, player: netease))
    expectPosition(tracker, at: 131, 15.7)
}

@Test func 开播后重报的零秒不算() {
    var tracker = PlaybackTracker()
    for time in [10, 11.7, 13.4] {
        tracker.ingest(report(elapsed: 0, measuredAt: time, receivedAt: time, player: netease))
    }
    expectPosition(tracker, at: 60, 50)
}

@Test func 回到开头不当成重报() {
    // 在播放器里按上一首，离开播有 4 秒。
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 0, measuredAt: 10, receivedAt: 10, player: netease))
    tracker.ingest(report(elapsed: 0, measuredAt: 14, receivedAt: 14, player: netease))
    expectPosition(tracker, at: 20, 6)
    // 在我们这里按的，隔多近都算。
    tracker.expectRestart()
    tracker.ingest(report(elapsed: 0, measuredAt: 21, receivedAt: 21, player: spotify))
    expectPosition(tracker, at: 25, 4)
}

@Test func 旧进度配上新时刻不算() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 10.477, measuredAt: 10.477, receivedAt: 10.5, player: spotify))
    tracker.ingest(report(elapsed: 10.477, measuredAt: 45, receivedAt: 45, player: spotify))
    expectPosition(tracker, at: 60, 60)
    // 别的播放器没有这个毛病，再报同一处就是又跳到了那里。
    var music = PlaybackTracker()
    music.ingest(report(elapsed: 30.25, measuredAt: 100, receivedAt: 100, player: "com.apple.Music"))
    music.ingest(report(elapsed: 30.25, measuredAt: 110, receivedAt: 110, player: "com.apple.Music"))
    expectPosition(music, at: 111, 31.25)
}

@Test func 歌手晚到不从头计时() {
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 0, measuredAt: 10, receivedAt: 10, artist: ""))
    tracker.ingest(report(elapsed: 0, measuredAt: 10, receivedAt: 10.5))
    expectPosition(tracker, at: 12, 2)
}

@Test func 单曲循环误报暂停时按速率判断() {
    let looping = report(playing: false, rate: 1, elapsed: 0, measuredAt: 10, receivedAt: 10, player: "com.kugou.mac.Music")
    #expect(looping.isPlaying)
    // 酷我暂停时速率也是 1，不能照搬。
    #expect(!report(playing: false, rate: 1, elapsed: 0, measuredAt: 10, receivedAt: 10, player: "com.wenyu.kwplayermac").isPlaying)
}

@Test func 问到准确进度后校准() {
    // 广告后的第一首，系统晚 2.4 秒才说从 0 开始。
    var tracker = PlaybackTracker()
    tracker.ingest(report(elapsed: 0, measuredAt: 12.4, receivedAt: 12.4, player: spotify))
    tracker.calibrate(to: 5, at: 15)
    expectPosition(tracker, at: 60, 50)
}
