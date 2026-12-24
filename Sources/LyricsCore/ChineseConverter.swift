import Foundation

/// 用 OpenCC 词典做简繁转换：优先匹配最长的词，再逐字替换。
/// 系统自带的转换只认单字，会把"头发"变成"頭發"。
public struct ChineseConverter: Sendable {
    public enum Direction: String, CaseIterable, Sendable { case simplified, traditional }

    private let table: [String: String]
    /// 以某个字开头的词最长有几个字，避免每个位置都从最长的词试起。
    private let longest: [Character: Int]

    /// `directory` 里是 OpenCC 的 `STPhrases.txt` 等文件。
    public init(_ direction: Direction, directory: URL) throws {
        let prefix = direction == .traditional ? "ST" : "TS"
        var table: [String: String] = [:]
        var longest: [Character: Int] = [:]
        for name in ["Characters", "Phrases"] {
            let text = try String(contentsOf: directory.appending(path: "\(prefix)\(name).txt"), encoding: .utf8)
            for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                let fields = line.split(separator: "\t")
                guard fields.count == 2, let first = fields[0].first, let value = fields[1].split(separator: " ").first else { continue }
                table[String(fields[0])] = String(value)
                longest[first] = max(longest[first] ?? 0, fields[0].count)
            }
        }
        (self.table, self.longest) = (table, longest)
    }

    public func convert(_ text: String) -> String {
        let characters = Array(text)
        var output = ""
        var index = 0
        scan: while index < characters.count {
            for length in stride(from: min(longest[characters[index]] ?? 0, characters.count - index), to: 0, by: -1) {
                if let value = table[String(characters[index..<index + length])] {
                    output += value
                    index += length
                    continue scan
                }
            }
            output.append(characters[index])
            index += 1
        }
        return output
    }

    /// 只转换中文：日文歌的汉字不动，它的中文译文仍然转换。
    public func convert(_ lyrics: Lyrics) -> Lyrics {
        let convertsText = Self.isChinese(lyrics.lines.map(\.text))
        let convertsTranslation = Self.isChinese(lyrics.lines.compactMap(\.translation))
        guard convertsText || convertsTranslation else { return lyrics }
        return Lyrics(lines: lyrics.lines.map { line in
            let translation = convertsTranslation ? line.translation.map(convert) : line.translation
            guard convertsText else { return line.with(translation: translation) }
            if let converted = LyricLine(words: convert(line.words), end: line.end, translation: translation) { return converted }
            return LyricLine(text: convert(line.text), start: line.start, end: line.end, translation: translation)
        }) ?? lyrics
    }

    /// 逐字歌词常常一个字一段，词要连起来看才转得对，转完再按原来的字数切开。
    private func convert(_ words: [LyricWord]) -> [LyricWord] {
        let text = words.map(\.text).joined()
        let converted = Array(convert(text))
        let isAligned = converted.count == text.count
        var index = 0
        return words.map { word in
            defer { index += word.text.count }
            let text = isAligned ? String(converted[index..<index + word.text.count]) : convert(word.text)
            return LyricWord(text: text, start: word.start, end: word.end)
        }
    }

    /// 中文歌里偶尔也有"の"，所以看假名占的比例。
    static func isChinese(_ texts: [String]) -> Bool {
        var (ideographs, kana) = (0, 0)
        for scalar in texts.lazy.flatMap(\.unicodeScalars) {
            if (0x3040...0x30FF).contains(scalar.value) { kana += 1 } else if scalar.properties.isIdeographic { ideographs += 1 }
        }
        return ideographs > 0 && kana * 10 < ideographs
    }
}

private extension LyricLine {
    func with(translation: String?) -> LyricLine {
        LyricLine(words: words, end: end, translation: translation)
            ?? LyricLine(text: text, start: start, end: end, translation: translation)
    }
}
