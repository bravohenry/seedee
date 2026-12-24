import Foundation

/// 各播放器上报“正在播放”时的怪癖。没列出的播放器按上报的原样采信。
///
/// 内容整理自 Lyrimuse 的源码，主要是 shared/players.json 和 KuwoSessionAnchor.swift，没有逐个在真机上核对。
/// GPL-3.0，github.com/Yudaotor/lyrimuse，提交 aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb，
/// 作者 Yudaotor、wutongyuonce、yongchaowang17-ui。2026-12-24 为 Seedee 改写。
/// QQ 音乐的读数形状另参考 MxIris MusicPlayer（MPL-2.0，见 WholeSecondCorrection.swift）。
public struct PlayerQuirks: Hashable, Sendable {
    public enum Repeats: Sendable {
        case never
        /// 开播后不久把 0 秒再报一次，配上新的时刻。第一份才对得上出声。
        case start
        /// 播放中也会把旧进度配上新的时刻再报。
        case anything
    }

    /// 进度只有整秒，只会偏小，偶尔再少一秒。
    public var reportsWholeSeconds = false
    public var repeats = Repeats.never
    /// 单曲循环绕回开头后一直报暂停，速率却是 1。真暂停时速率是 0。
    public var playsWheneverRateIsPositive = false
    /// 报出的进度比出声早多少秒。
    public var lead: TimeInterval = 0

    public init(for player: String?) {
        switch player {
        case "com.tencent.QQMusicMac":
            reportsWholeSeconds = true
        case "com.netease.163music":
            reportsWholeSeconds = true
            repeats = .start
        case "com.spotify.client":
            repeats = .anything
        case "com.soda.music", "com.foobar2000.mac", "com.github.th-ch.youtube-music", "com.colliderli.iina":
            repeats = .start
        case "com.kugou.mac.Music":
            playsWheneverRateIsPositive = true
        case "com.wenyu.kwplayermac":
            lead = 0.14
        default:
            break
        }
    }
}

extension PlaybackReport {
    /// 换算成大家通用的说法，之后不用再关心是哪个播放器。
    public var normalized: PlaybackReport {
        let quirks = PlayerQuirks(for: player)
        var report = self
        if quirks.playsWheneverRateIsPositive, let rate, rate > 0 { report.isPlaying = true }
        if report.isPlaying { report.timestamp = timestamp.map { $0 + quirks.lead } }
        return report
    }
}

extension Track {
    /// 播放器常先报歌名，过一会儿才补上歌手和专辑。
    func isSameSong(as earlier: Track) -> Bool {
        title == earlier.title
            && (artist == earlier.artist || earlier.artist.isEmpty)
            && (album == earlier.album || earlier.album.isEmpty)
    }
}
