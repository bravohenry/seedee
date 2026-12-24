import Foundation

public struct LyricWord: Hashable, Codable, Sendable {
    /// 原文，包含它后面的空格。一行里所有词连起来就是整行。
    public var text: String
    public var start: TimeInterval
    public var end: TimeInterval

    public init(text: String, start: TimeInterval, end: TimeInterval) {
        self.text = text
        self.start = start
        self.end = max(start, end)
    }
}

public struct LyricLine: Hashable, Codable, Sendable {
    public let text: String
    public let start: TimeInterval
    /// 没有结束时间的格式（普通 LRC）为 nil，表示一直唱到下一行。
    public let end: TimeInterval?
    /// 只有逐行时间轴时为空。
    public let words: [LyricWord]
    public internal(set) var translation: String?

    public init(text: String, start: TimeInterval, end: TimeInterval? = nil, translation: String? = nil) {
        self.text = text
        self.start = start
        self.end = end
        self.words = []
        self.translation = translation
    }

    /// 逐字行的文字和起止时间都由词决定，避免两份数据对不上。
    public init?(words: [LyricWord], end: TimeInterval? = nil, translation: String? = nil) {
        var words = words
        while let last = words.last, last.text.allSatisfy(\.isWhitespace) { words.removeLast() }
        guard let first = words.first, var last = words.last else { return nil }
        while last.text.last?.isWhitespace == true { last.text.removeLast() }
        words[words.count - 1] = last
        self.words = words
        self.text = words.map(\.text).joined()
        self.start = first.start
        self.end = max(end ?? last.end, last.end)
        self.translation = translation
    }
}

public struct Lyrics: Hashable, Codable, Sendable {
    /// 按开始时间排序。
    public let lines: [LyricLine]

    public init?(lines: [LyricLine]) {
        guard lines.contains(where: { !$0.text.isEmpty }) else { return nil }
        self.lines = lines
            .filter { !$0.text.isEmpty }
            .enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)
    }

    /// 译文另成一份时，按时间配到各句上。两份的时间常差零点几秒，差得更多的不要。
    public func translated(by translations: Lyrics) -> Lyrics {
        var lines = lines
        for translation in translations.lines {
            let index = lines.indices.min { abs(lines[$0].start - translation.start) < abs(lines[$1].start - translation.start) }!
            // "//" 表示这一句不用翻译。
            guard abs(lines[index].start - translation.start) < 0.5, lines[index].translation == nil,
                  translation.text != "//", translation.text != lines[index].text else { continue }
            lines[index].translation = translation.text
        }
        return Lyrics(lines: lines)!
    }

    /// 有自己时间点的字词占全部字词的比例，0...1。中日文按字算，其他文字按单词算。
    /// 有些号称"逐字"的歌词其实整句只有一个时间点，靠它区分。
    public var wordTiming: Double {
        let total = lines.reduce(0) { $0 + Self.unitCount($1.text) }
        let timed = lines.reduce(0) { $0 + $1.words.count }
        return total > 0 ? min(1, Double(timed) / Double(total)) : 0
    }

    public var isWordSynced: Bool { wordTiming >= 0.5 }

    /// 日文和中文共用汉字，靠假名区分。
    public var isJapanese: Bool {
        lines.contains { $0.text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) } }
            && !ChineseConverter.isChinese(lines.map(\.text))
    }

    private static func unitCount(_ text: String) -> Int {
        var count = 0
        var isInWord = false
        for scalar in text.unicodeScalars {
            let isIdeographic = scalar.properties.isIdeographic || (0x3040...0x30FF).contains(scalar.value)
            let isWordPart = !isIdeographic && (scalar.properties.isAlphabetic || scalar.properties.numericType != nil)
            if isIdeographic || (isWordPart && !isInWord) { count += 1 }
            isInWord = isWordPart || (isInWord && (scalar == "'" || scalar == "’"))
        }
        return count
    }
}

public struct LyricsCursor: Hashable, Sendable {
    /// 间奏、前奏和结尾时为 nil。
    public var current: Int?
    public var next: Int?
    /// 光标下一次变化的播放位置。
    public var until: TimeInterval?
}

extension Lyrics {
    /// 一行唱完后，若离下一行还有这么久，就当作间奏，不再停留在旧歌词上。
    static let interludeGap: TimeInterval = 4
    package static let holdAfterEnd: TimeInterval = 1

    public func cursor(at position: TimeInterval) -> LyricsCursor {
        var low = 0
        var high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].start <= position { low = middle + 1 } else { high = middle }
        }
        let next = low < lines.count ? low : nil
        let nextStart = next.map { lines[$0].start }
        guard low > 0 else { return LyricsCursor(current: nil, next: next, until: nextStart) }

        let current = low - 1
        if let end = lines[current].end, (nextStart ?? .infinity) - end > Self.interludeGap {
            let leave = end + Self.holdAfterEnd
            return position < leave
                ? LyricsCursor(current: current, next: next, until: leave)
                : LyricsCursor(current: nil, next: next, until: nextStart)
        }
        return LyricsCursor(current: current, next: next, until: nextStart)
    }
}
