import Foundation
import NowPlaying
import QuartzCore

/// 直接问 Spotify 放到哪了。它交给系统的进度有时晚两三秒，有时是旧的。
///
/// 校准的流程和各处等待时间（包括 LyricsController 里的）参考 Lyrimuse 的 SpotifyPositionProbe.swift：
/// GPL-3.0，github.com/Yudaotor/lyrimuse，提交 aec5407ec6ca8ab563e75bb4a83dd4d2a6afb1cb，
/// 作者 Yudaotor。2026-12-24 为 Seedee 改写。
enum SpotifyApp {
    static let bundleID = "com.spotify.client"

    struct Reading: Sendable {
        var title: String
        var position: TimeInterval
        var hostTime: TimeInterval
    }

    /// 隔半秒读两次，走得正常才算数：刚开播和卡顿时它的进度会停住。
    /// 用户不允许控制 Spotify 时会抛错。没有在运行时返回 nil，不会把它打开。
    static func position() async throws -> Reading? {
        guard let first = try await read() else { return nil }
        try await Task.sleep(for: .milliseconds(500))
        guard let second = try await read(), second.title == first.title else { return nil }
        let advance = (second.position - first.position) / (second.hostTime - first.hostTime)
        return (0.5...1.5).contains(advance) ? second : nil
    }

    enum Switch: String { case shuffling, repeating }

    /// 随机和循环。Spotify 没有把它们交给系统，只能用脚本，也没有单曲循环。
    /// 给了 `toggled` 就先把它拨到另一边。没有在运行时返回 nil，不会把它打开。
    static func modes(toggling toggled: Switch? = nil) async throws -> PlaybackControls? {
        // 改完马上读，读到的可能还是旧的。
        let change = toggled.map { "set \($0.rawValue) to not \($0.rawValue)\n    delay 0.2" } ?? ""
        let answer = try await MusicApp.run("""
        if application id "com.spotify.client" is not running then return ""
        tell application id "com.spotify.client"
            \(change)
            return (shuffling as text) & " " & (repeating as text)
        end tell
        """, [])
        let parts = answer.split(separator: " ")
        guard parts.count == 2 else { return nil }
        return PlaybackControls(shuffles: parts[0] == "true", loop: parts[1] == "true" ? .all : .off)
    }

    private static func read() async throws -> Reading? {
        let start = CACurrentMediaTime()
        // 毫秒取整再传，小数点在有的地区会写成逗号。
        let answer = try await MusicApp.run("""
        if application id "com.spotify.client" is not running then return ""
        tell application id "com.spotify.client"
            if player state is not playing then return ""
            return ((player position * 1000) as integer as text) & linefeed & name of current track
        end tell
        """, [])
        let end = CACurrentMediaTime()
        let parts = answer.split(separator: "\n", maxSplits: 1)
        guard parts.count == 2, let milliseconds = Double(parts[0]) else { return nil }
        return Reading(title: String(parts[1]), position: milliseconds / 1000, hostTime: (start + end) / 2)
    }
}
