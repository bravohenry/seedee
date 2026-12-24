import Foundation

/// 去掉混在歌词里的"作词：某某"、歌名行和用户自己指定的内容。只影响显示，不改存下来的歌词。
public struct LyricsFilter: Sendable {
    private let track: Track
    private let keywords: [String]
    private let patterns: [NSRegularExpression]

    /// `rules` 沿用 LyricsX 的写法：普通文字按包含匹配，以 "/" 开头的是正则表达式。写错的正则会被忽略。
    public init(track: Track, rules: [String] = []) {
        self.track = track
        let rules = rules.filter { !$0.allSatisfy(\.isWhitespace) }
        keywords = rules.filter { !$0.hasPrefix("/") }
        patterns = rules.filter { $0.hasPrefix("/") && $0.count > 1 }.compactMap {
            try? NSRegularExpression(pattern: String($0.dropFirst()), options: .caseInsensitive)
        }
    }

    /// 全部被去掉时返回 nil，例如只有制作人员名单的纯音乐。
    public func callAsFunction(_ lyrics: Lyrics) -> Lyrics? {
        let kept = lyrics.lines.enumerated().filter { index, line in
            !(Self.isCredit(line.text) || (index < 3 && isHeading(line.text)) || matchesRule(line.text))
        }
        return kept.count == lyrics.lines.count ? lyrics : Lyrics(lines: kept.map(\.element))
    }

    /// LyricsX 只要出现"歌手""演唱"就删，会误删真正的歌词。这里要求是"职务：人名"的写法。
    static func isCredit(_ text: String) -> Bool {
        guard let colon = text.firstIndex(where: { ":：∶".contains($0) }) else {
            return text.contains(/^\s*(?:此歌曲为没有填词的纯音乐|纯音乐，请欣赏)/)
        }
        let label = text[..<colon]
        guard label.count <= 40 else { return false }
        // 整个标签都要由职务词组成，"鼓声响起：" 这样的歌词不算。
        let chinese = /^[\s\[（(【]*(?:原|总|總|配|联合|聯合|音[乐樂]|作[词詞曲]|填[词詞]|[词詞曲]|[编編][曲写寫]|[制製]作|[监監][制製]|混音|[录錄]音|母[带帶]|和[声聲音]|人[声聲]|吉他|[贝貝]斯|鼓|[键鍵][盘盤]|[钢鋼]琴|弦[乐樂]|演唱|原唱|翻唱|歌手|歌名|歌曲|[专專][辑輯]|[发發]行|出品|[统統]筹|策[划劃]|企[划劃]|封面|[设設][计計]|歌[词詞]|翻[译譯]|字幕|工程|公司|助理|人|[师師]|室|者|手|OP|SP|[A-Za-z\s\/&、.·()（）])+[\]）)】]*\s*$/
        let hasIdeograph = label.unicodeScalars.contains { $0.properties.isIdeographic }
        let english = /^\s*(?:lyrics?|lyricist|music|composer|composed|written|words|arrange[rd]?|arrangement|produce[rd]|producers|mix(?:ed|ing)|master(?:ed|ing)|record(?:ed|ing)|vocals?|guitars?|bass|drums|piano|keyboards?|title|song|album|artist|singer|by)(?:\s+(?:by|engineer|producer|arrangement))?\s*$/
        return hasIdeograph ? label.contains(chinese) : label.contains(english.ignoresCase()) || ["OP", "SP"].contains(label.trimmingCharacters(in: .whitespaces))
    }

    /// 开头的"晴天 - 周杰伦"。歌词第一句恰好是歌名时没有歌手，不受影响。
    private func isHeading(_ text: String) -> Bool {
        let line = TrackMatching.fold(text)
        let title = TrackMatching.Title(track.title).main
        guard !title.isEmpty, let range = line.range(of: title) else { return false }
        let rest = line.replacingCharacters(in: range, with: "")
        return TrackMatching.names(track.artist).contains { rest == $0 || (rest.contains($0) && text.contains(/\s[-–—]\s/)) }
    }

    private func matchesRule(_ text: String) -> Bool {
        keywords.contains { text.range(of: $0, options: .caseInsensitive) != nil }
            || patterns.contains { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }
    }
}
