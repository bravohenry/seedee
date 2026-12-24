import Foundation

extension Lyrics {
    /// 导出为 LRCX。逐字和译文写在附加行里，只认 LRC 的软件仍能读出歌词本身。
    public func lrcx(title: String, artist: String) -> String {
        var output = ["[ti:\(title)]", "[ar:\(artist)]"]
        for (index, line) in lines.enumerated() {
            let tag = Self.timeTag(line.start)
            output.append(tag + line.text)
            if let translation = line.translation { output.append("\(tag)[tr]\(translation)") }
            if !line.words.isEmpty { output.append("\(tag)[tt]\(Self.inlineTags(of: line))") }
            // LRC 没有结束时间，用空行表示这一句到此为止。
            if let end = line.end, index + 1 == lines.count || end < lines[index + 1].start {
                output.append(Self.timeTag(end))
            }
        }
        return output.joined(separator: "\n") + "\n"
    }

    private static func inlineTags(of line: LyricLine) -> String {
        var tags: [String] = []
        var count = 0
        for word in line.words {
            let start = "<\(milliseconds(word.start - line.start)),\(count)>"
            if tags.last != start { tags.append(start) }
            count += word.text.count
            tags.append("<\(milliseconds(word.end - line.start)),\(count)>")
        }
        return tags.joined()
    }

    private static func milliseconds(_ time: TimeInterval) -> Int { Int((time * 1000).rounded()) }

    private static func timeTag(_ time: TimeInterval) -> String {
        let total = milliseconds(time)
        func pad(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return "[\(pad(total / 60_000, 2)):\(pad(total / 1000 % 60, 2)).\(pad(total % 1000, 3))]"
    }
}
