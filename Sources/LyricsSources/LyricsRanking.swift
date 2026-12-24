import Foundation
import LyricsCore

/// 给同一首歌的候选排先后，并认出实际上相同的几份。
enum LyricsRanking {
    /// 从好到坏，一样好的保持原来的先后。`duration` 是正在播放的歌的时长。
    static func ordered(_ candidates: [FoundLyrics], duration: TimeInterval?) -> [FoundLyrics] {
        let contents = candidates.map(Content.init)
        let comparable = candidates.indices.filter { candidates[$0].match > 0 && !candidates[$0].isInstrumental }
        let bestMatch = comparable.map { candidates[$0].match }.max() ?? 0
        // 各家互相印证。文字和所有的比；时间只和时长最接近的比，别的版本本来就差几秒。
        let texts = Votes(comparable, in: candidates) { contents[$0].shift(to: contents[$1]) != nil }
        let timings = Votes(comparable.filter { candidates[$0].match >= bestMatch - 0.1 }, in: candidates) {
            contents[$0].shift(to: contents[$1]).map { $0 < 0.8 } ?? false
        }
        let scores = candidates.indices.map { index in
            let candidate = candidates[index]
            guard candidate.match > 0 else {
                // 只是名字相近的，时长越接近越靠前。
                guard let duration, let other = candidate.duration else { return -1000.0 }
                return -abs(duration - other)
            }
            // 与多数对不上的，不是时间错了，就是贴错了歌词，逐字也不要。
            if texts.isOutvoted(index) || timings.isOutvoted(index) { return candidate.match - 0.2 }
            // 和最像的差不多才比逐字和译文，否则不插电版会因为是逐字的，排到正在播放的版本前面。
            let richness = candidate.match >= bestMatch - 0.2 ? candidate.richness : 0
            return candidate.match + richness
        }
        return candidates.indices.sorted { (scores[$1], $0) < (scores[$0], $1) }.map { candidates[$0] }
    }

    /// 去掉和前面某一份相同的。
    static func distinct(_ candidates: [FoundLyrics]) -> [FoundLyrics] {
        var kept: [(found: FoundLyrics, content: Content)] = []
        for candidate in candidates {
            let content = Content(candidate)
            if !kept.contains(where: { $0.content.covers(content) }) { kept.append((candidate, content)) }
        }
        return kept.map(\.found)
    }

    /// 用户看了 `a` 觉得不对，换成 `b` 也不会有区别。
    static func isSame(_ a: FoundLyrics, _ b: FoundLyrics) -> Bool { Content(a).covers(Content(b)) }

    /// 每家一票，同一家的几份平分：LRCLIB 常有十几份同样的副本，按份数算会压过其他几家。
    private struct Votes {
        private var shares: [Double] = []
        private var hasMajority = false

        init(_ voters: [Int], in candidates: [FoundLyrics], agree: (Int, Int) -> Bool) {
            let sources = Dictionary(grouping: voters) { candidates[$0].source }.values
            guard !sources.isEmpty else { return }
            shares = candidates.indices.map { index in
                sources.reduce(0) { sum, copies in
                    sum + Double(copies.count { $0 == index || agree(index, $0) }) / Double(copies.count)
                } / Double(sources.count)
            }
            hasMajority = voters.contains { shares[$0] > 0.5 }
        }

        /// 多数来源另有一致的说法。
        func isOutvoted(_ index: Int) -> Bool { hasMajority && shares[index] <= 0.5 }
    }

    private struct Content {
        /// 每句歌词的开头（`fold` 过）在哪些时刻唱。有的来源把两句并成一句，只有开头相同。
        private var starts: [String: [TimeInterval]] = [:]
        private var lineCount = 0
        private var length = 0
        private var hasTranslation = false

        init(_ found: FoundLyrics) {
            for line in found.lyrics.lines {
                let text = TrackMatching.fold(line.text)
                guard !text.isEmpty else { continue }
                starts[String(text.prefix(12)), default: []].append(line.start)
                lineCount += 1
                length += text.count
                hasTranslation = hasTranslation || line.translation != nil
            }
        }

        /// 相同的句子通常差几秒。各家断句不同，所以不要求每句都有；相同的太少就没法比较，返回 nil。
        func shift(to other: Content) -> TimeInterval? {
            let shifts = starts.flatMap { text, times in
                other.starts[text].map { candidates in times.map { time in candidates.map { abs($0 - time) }.min()! } } ?? []
            }.sorted()
            let fewest = min(lineCount, other.lineCount)
            return shifts.count >= max(min(3, fewest), fewest / 10, 1) ? shifts[shifts.count / 2] : nil
        }

        /// 时间和文字都差不多，而且 `other` 没有多出译文或段落。
        func covers(_ other: Content) -> Bool {
            guard hasTranslation || !other.hasTranslation, length > 0, (0.8...1.25).contains(Double(other.length) / Double(length)),
                  let shift = shift(to: other) else { return false }
            return shift < 0.5
        }
    }
}
