import Foundation

/// 与 Apple Music 的 AppleScript 往来。第一次使用时系统会问用户是否允许。
enum MusicApp {
    static let bundleID = "com.apple.Music"

    struct ScriptError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    /// 只有正在播放的仍是这首歌时才写。
    static func write(_ lyrics: String, toTrackNamed title: String) async throws {
        let result = try await run("""
        on run argv
            tell application "Music"
                if name of current track is not item 1 of argv then return "changed"
                set lyrics of current track to item 2 of argv
            end tell
            return "ok"
        end run
        """, [title, lyrics])
        if result != "ok" { throw ScriptError(message: String(localized: "已经切到别的歌，没有写入。")) }
    }

    /// 歌曲里存的正是这份歌词时才清掉，用户自己放的歌词不动。
    static func clear(_ lyrics: String, fromTrackNamed title: String) async throws {
        // Music 可能改写换行符，所以逐段比较。
        _ = try await run("""
        on run argv
            tell application "Music"
                if name of current track is not item 1 of argv then return
                set existing to lyrics of current track
                if paragraphs of existing is (paragraphs of item 2 of argv) then set lyrics of current track to ""
            end tell
        end run
        """, [title, lyrics])
    }

    /// 正在播放的本地文件。流媒体歌曲没有文件，返回 nil。
    static func currentAudioFile() async -> URL? {
        let path = try? await run("on run\ntell application \"Music\" to return POSIX path of (get location of current track)\nend run", [])
        return path.flatMap { $0.hasPrefix("/") ? URL(filePath: $0) : nil }
    }

    /// 歌词作为参数传入，不拼进脚本，里面的引号不会改变脚本的意思。
    static func run(_ script: String, _ arguments: [String]) async throws -> String {
        try await Task.detached {
            let process = Process()
            let (output, errors) = (Pipe(), Pipe())
            process.executableURL = URL(filePath: "/usr/bin/osascript")
            process.arguments = ["-e", script] + arguments
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw ScriptError(message: message.contains("-1743")
                    ? String(localized: "请在“系统设置 › 隐私与安全性 › 自动化”里允许 Seedee 控制 Music。")
                    : message)
            }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }
}
