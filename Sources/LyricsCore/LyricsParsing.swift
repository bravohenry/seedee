import Foundation
import Yams

public enum LyricsFormat: String, CaseIterable, Sendable {
    /// LyricsX 的 LRCX：LRC 之外，用 `[tr]` 行写译文、`[tt]` 行写逐字时间。
    case ttml, lrcx, lrc, lyricsfile
    /// 网易云音乐的逐字歌词。
    case yrc

    public func parse(_ text: String) -> Lyrics? {
        switch self {
        case .ttml: TTMLParser.parse(text)
        case .lrcx, .lrc: LRCParser.parse(text)
        case .lyricsfile: LyricsfileParser.parse(text)
        case .yrc: YRCParser.parse(text)
        }
    }

    /// 用户拖进来或粘贴的内容，不靠扩展名判断格式。
    public static func parseAny(_ text: String) -> Lyrics? {
        text.contains("<tt") ? ttml.parse(text) : lrcx.parse(text) ?? lyricsfile.parse(text)
    }
}

/// 普通 LRC、带 `<mm:ss.xx>` 逐字标签的增强 LRC，以及 LRCX。
enum LRCParser {
    static func parse(_ text: String) -> Lyrics? {
        let lineTag = /\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]/
        let offsetTag = /\[offset:\s*([+-]?\d+)\s*\]/.ignoresCase()
        // offset 为正表示歌词要提前出现。
        let offset = text.firstMatch(of: offsetTag).flatMap { Double($0.1) }.map { $0 / 1000 } ?? 0

        var entries: [(start: TimeInterval, body: Substring)] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            var rest = rawLine.drop(while: \.isWhitespace)
            var starts: [TimeInterval] = []
            // 一行可以带多个时间标签，表示同一句在多处重复。
            while let match = rest.prefixMatch(of: lineTag), let time = seconds(match.1, match.2) {
                starts.append(max(0, time - offset))
                rest = rest[match.range.upperBound...].drop(while: \.isWhitespace)
            }
            for start in starts { entries.append((start, rest)) }
        }
        let order = entries.indices.sorted { (entries[$0].start, $0) < (entries[$1].start, $1) }
        let sorted = order.map { entries[$0] }

        var lines: [LyricLine] = []
        var index = 0
        while index < sorted.count {
            // 同一时间点的第二行是译文。
            var group = [sorted[index].body]
            let start = sorted[index].start
            index += 1
            while index < sorted.count, sorted[index].start == start {
                group.append(sorted[index].body)
                index += 1
            }
            let end = index < sorted.count ? sorted[index].start : nil
            var translation: String?
            var timeTags: Substring?
            var bodies: [Substring] = []
            for body in group where !body.allSatisfy(\.isWhitespace) {
                guard let match = body.prefixMatch(of: /\[(tt|tr|fu|ro)(?::[^\]]*)?\]/) else {
                    bodies.append(body)
                    continue
                }
                let content = body[match.range.upperBound...]
                if match.1 == "tt" { timeTags = content }
                if match.1 == "tr", translation == nil { translation = plain(content) }
            }
            // 空行只用来标记上一行结束。
            guard let body = bodies.first else { continue }
            if translation == nil, bodies.count > 1 { translation = plain(bodies[1]) }
            let followedByBlank = index < sorted.count && sorted[index].body.allSatisfy(\.isWhitespace)

            let words = timeTags.map { inlineWords(in: plain(body), tags: $0, lineStart: start, lineEnd: end) }
                ?? words(in: body, lineEnd: end, offset: offset)
            if let line = LyricLine(words: words, translation: translation) {
                lines.append(line)
            } else {
                lines.append(LyricLine(
                    text: plain(body), start: start, end: followedByBlank ? end : nil, translation: translation))
            }
        }
        return Lyrics(lines: lines)
    }

    private static func words(in body: Substring, lineEnd: TimeInterval?, offset: TimeInterval) -> [LyricWord] {
        let wordTag = /<(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)>/
        let tags = body.matches(of: wordTag).compactMap { match in
            seconds(match.1, match.2).map { (time: max(0, $0 - offset), range: match.range) }
        }
        return tags.indices.compactMap { index in
            let tag = tags[index]
            let next = index + 1 < tags.count ? tags[index + 1] : nil
            let text = body[tag.range.upperBound..<(next?.range.lowerBound ?? body.endIndex)]
            guard !text.isEmpty else { return nil }
            return LyricWord(text: String(text), start: tag.time, end: next?.time ?? lineEnd ?? tag.time + 1)
        }
    }

    /// LRCX 的 `<毫秒,字数>…<总毫秒>`：从句首算起，到这个时刻唱到了第几个字。
    private static func inlineWords(
        in text: String, tags: Substring, lineStart: TimeInterval, lineEnd: TimeInterval?
    ) -> [LyricWord] {
        let characters = Array(text)
        var stops = tags.matches(of: /<(\d+),(\d+)>/).compactMap { match -> (time: TimeInterval, index: Int)? in
            guard let milliseconds = Double(match.1), let index = Int(match.2) else { return nil }
            return (lineStart + milliseconds / 1000, min(index, characters.count))
        }
        guard let last = stops.last, zip(stops, stops.dropFirst()).allSatisfy({ $0.index <= $1.index }) else { return [] }
        stops[0].index = 0
        if last.index < characters.count {
            let duration = tags.firstMatch(of: /<(\d+)>/).flatMap { Double($0.1) }
            stops.append((duration.map { lineStart + $0 / 1000 } ?? lineEnd ?? last.time + 1, characters.count))
        }
        return zip(stops, stops.dropFirst()).compactMap { from, to in
            // 下标不变的一段是停顿。
            from.index == to.index ? nil
                : LyricWord(text: String(characters[from.index..<to.index]), start: from.time, end: to.time)
        }
    }

    private static func plain(_ body: Substring) -> String {
        body.replacing(/<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>/, with: "").trimmingCharacters(in: .whitespaces)
    }

    private static func seconds(_ minutes: Substring, _ seconds: Substring) -> TimeInterval? {
        guard let minutes = Double(minutes), let seconds = Double(seconds.replacing(":", with: ".")) else { return nil }
        return minutes * 60 + seconds
    }
}

/// `[行起点,时长](字起点,时长,0)字(字起点,时长,0)字`，单位毫秒。开头的制作信息是 JSON，不带时间标签。
enum YRCParser {
    static func parse(_ text: String) -> Lyrics? {
        func seconds(_ milliseconds: Substring) -> TimeInterval { (Double(milliseconds) ?? 0) / 1000 }
        return Lyrics(lines: text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let head = line.prefixMatch(of: /\[(\d+),(\d+)\]/) else { return nil }
            let tags = line.matches(of: /\((\d+),(\d+),-?\d+\)/)
            let words = tags.indices.map { index in
                let (tag, next) = (tags[index], index + 1 < tags.count ? tags[index + 1].range.lowerBound : line.endIndex)
                let start = seconds(tag.1)
                return LyricWord(text: String(line[tag.range.upperBound..<next]), start: start, end: start + seconds(tag.2))
            }
            return LyricLine(words: words.filter { !$0.text.isEmpty }, end: seconds(head.1) + seconds(head.2))
        })
    }
}

/// LRCLIB 的 Lyricsfile（YAML），是它唯一带逐字时间的格式。
enum LyricsfileParser {
    private struct File: Decodable {
        struct Line: Decodable {
            struct Word: Decodable {
                var text: String
                var start_ms: Double
                var end_ms: Double?
            }
            var text: String
            var start_ms: Double?
            var end_ms: Double?
            var words: [Word]?
        }
        var lines: [Line]?
    }

    static func parse(_ text: String) -> Lyrics? {
        guard let file = try? YAMLDecoder().decode(File.self, from: text) else { return nil }
        let lines: [LyricLine] = (file.lines ?? []).compactMap { line in
            let end = line.end_ms.map { $0 / 1000 }
            let source = line.words ?? []
            let words = source.indices.map { index in
                let start = source[index].start_ms / 1000
                let next = index + 1 < source.count ? source[index + 1].start_ms / 1000 : nil
                return LyricWord(
                    text: source[index].text, start: start,
                    end: source[index].end_ms.map { $0 / 1000 } ?? next ?? end ?? start + 1)
            }
            if let line = LyricLine(words: words, end: end) { return line }
            guard let start = line.start_ms else { return nil }
            return LyricLine(text: line.text.trimmingCharacters(in: .whitespaces), start: start / 1000, end: end)
        }
        return Lyrics(lines: lines)
    }
}

/// AMLL / Apple Music 风格的 TTML：`<p>` 是一行，里面的 `<span>` 是一个词。
final class TTMLParser: NSObject, XMLParserDelegate {
    private enum Role { case word, translation, ignored }
    private struct Span { var role: Role; var language: String?; var text = ""; var start: TimeInterval?; var end: TimeInterval? }

    private var lines: [LyricLine] = []
    private var isInLine = false
    private var lineStart: TimeInterval?
    private var lineEnd: TimeInterval?
    private var looseText = ""
    private var words: [LyricWord] = []
    private var translation: String?
    private var translationRank = Int.max
    private var spans: [Span] = []
    private let languages: [Locale.Language]

    private init(languages: [String]) { self.languages = languages.map(Locale.Language.init(identifier:)) }

    /// 有的歌带十种语言的译文，取 `languages` 里排最前的那种。一种都不是时取第一份。
    static func parse(_ text: String, languages: [String] = Locale.preferredLanguages) -> Lyrics? {
        let delegate = TTMLParser(languages: languages)
        let parser = XMLParser(data: Data(text.utf8))
        parser.delegate = delegate
        return parser.parse() ? Lyrics(lines: delegate.lines) : nil
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
        qualifiedName: String?, attributes: [String: String]
    ) {
        let start = attributes["begin"].flatMap(Self.seconds)
        let end = attributes["end"].flatMap(Self.seconds)
        if name == "p" {
            isInLine = true
            (lineStart, lineEnd, looseText, words, translation, translationRank, spans) = (start, end, "", [], nil, .max, [])
        } else if name == "span", isInLine {
            let role: Role = switch attributes["ttm:role"] {
            case _ where spans.last?.role == .ignored: .ignored // 和声里的词跟着和声一起忽略
            case nil: .word
            case "x-translation": .translation
            default: .ignored // x-bg 和声、x-roman 音译：第一版不显示
            }
            spans.append(Span(role: role, language: attributes["xml:lang"], start: start, end: end))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard isInLine else { return }
        if spans.isEmpty {
            // 词与词之间的空格写在 span 外面，归给前一个词。
            if words.isEmpty { looseText += string } else { words[words.count - 1].text += string }
        } else {
            spans[spans.count - 1].text += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "span", let span = spans.popLast() {
            switch span.role {
            case .word:
                if let start = span.start, !span.text.isEmpty {
                    words.append(LyricWord(text: span.text, start: start, end: span.end ?? start))
                } else {
                    looseText += span.text
                }
            case .translation:
                let rank = rank(of: span.language)
                if translation == nil || rank < translationRank {
                    translation = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    translationRank = rank
                }
            case .ignored:
                break
            }
        } else if name == "p" {
            isInLine = false
            if let line = LyricLine(words: words, end: lineEnd, translation: translation) {
                lines.append(line)
            } else if let start = lineStart {
                let text = looseText.trimmingCharacters(in: .whitespacesAndNewlines)
                lines.append(LyricLine(text: text, start: start, end: lineEnd, translation: translation))
            }
        }
    }

    /// 越小越合用。语言相同但字形不同（简体与繁体）的稍差一点。
    private func rank(of language: String?) -> Int {
        guard let language = language.map(Locale.Language.init(identifier:)),
              let index = languages.firstIndex(where: { $0.languageCode == language.languageCode }) else { return .max }
        return index * 2 + (languages[index].script == language.script ? 0 : 1)
    }

    /// `1:02:03.456`、`02:03.456`、`3.456` 或 `3.456s`。
    private static func seconds(_ value: String) -> TimeInterval? {
        let parts = (value.hasSuffix("s") ? value.dropLast() : value[...]).split(separator: ":")
        guard !parts.isEmpty else { return nil }
        var total = 0.0
        for part in parts {
            guard let number = Double(part) else { return nil }
            total = total * 60 + number
        }
        return total
    }
}
