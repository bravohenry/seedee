import Foundation
import LyricsCore

/// https://github.com/amll-dev/amll-ttml-db —— 人工校对的逐字歌词，仓库以 CC0 发布。
/// 没有搜索接口，所以把索引（约 1.7 MB）下载到本地查，每天最多更新一次。
actor AMLLSource: LyricsSource {
    private struct Entry: Sendable {
        var titles: [String]
        /// 预先 `fold` 过的歌名，每次查找都要扫一遍全部记录。
        var foldedTitles: [String]
        var artists: [String]
        var file: String
    }
    private struct IndexLine: Decodable {
        var metadata: [Pair]
        var rawLyricFile: String
        /// 形如 ["musicName", ["晴天"]]。
        struct Pair: Decodable {
            var key: String
            var values: [String]
            init(from decoder: Decoder) throws {
                var container = try decoder.unkeyedContainer()
                key = try container.decode(String.self)
                values = try container.decode([String].self)
            }
        }
    }

    private static let base = URL(string: "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/")!
    private let indexFile: URL
    private var entries: [Entry]?
    private var loading: Task<[Entry], any Error>?

    init(cacheDirectory: URL) {
        indexFile = cacheDirectory.appending(path: "amll-index.jsonl")
    }

    func candidates(for query: TrackQuery, scope: SearchScope) async throws -> [FoundLyrics] {
        let prefix = TrackMatching.titlePrefix(of: query.track)
        let title = TrackMatching.fold(query.track.title)
        let matches = try await index().compactMap { entry -> (entry: Entry, match: Double)? in
            guard entry.foldedTitles.contains(where: { $0.hasPrefix(prefix) || (scope == .anything && $0.contains(title)) }) else { return nil }
            return query.match(titles: entry.titles, artists: entry.artists, duration: nil, scope: scope).map { (entry, $0) }
        }.sorted { $0.match > $1.match }.prefix(scope == .anything ? 8 : 3)

        return try await fetchAll(matches) { entry, match in
            guard let (data, _) = try await HTTP.get(Self.base.appending(path: "raw-lyrics/\(entry.file)")),
                  let lyrics = LyricsFormat.ttml.parse(String(decoding: data, as: UTF8.self)) else { return nil }
            // 索引里没有时长。歌词唱到了歌曲结束之后，说明是另一个更长的版本。
            let share = query.duration.map { lyrics.lines.last!.start / $0 }
            let isTooLong = share.map { $0 > 1 } ?? false
            if isTooLong, scope == .matching { return nil }
            var match = match
            // 正好唱到快结束，就当时长也对得上，否则人工校对过的反而排在后面。
            if match > 0, let share, (0.6...1).contains(share) {
                match = TrackMatching.score(
                    query.track, duration: query.duration, titles: entry.titles, artists: entry.artists, candidateDuration: query.duration) ?? match
            }
            return FoundLyrics(
                lyrics: lyrics, source: "AMLL TTML DB", title: entry.titles.first ?? "",
                artist: entry.artists.joined(separator: " / "), match: isTooLong ? 0 : match)
        }
    }

    /// 索引只下载一份，同时来的查找一起等它。查找被取消时下载继续，下一首歌就能用上。
    private func index() async throws -> [Entry] {
        if let entries, isIndexFresh { return entries }
        if let loading { return try await loading.value }
        let task = Task { try await load() }
        loading = task
        defer { loading = nil }
        return try await task.value
    }

    private var isIndexFresh: Bool {
        let modified = try? FileManager.default.attributesOfItem(atPath: indexFile.path)[.modificationDate] as? Date
        return modified.map { $0.timeIntervalSinceNow > -86_400 } ?? false
    }

    private func load() async throws -> [Entry] {
        if !isIndexFresh {
            do {
                if let (data, _) = try await HTTP.get(Self.base.appending(path: "metadata/raw-lyrics-index.jsonl")) {
                    try data.write(to: indexFile, options: .atomic)
                    entries = nil
                }
            } catch where FileManager.default.fileExists(atPath: indexFile.path) {
                // 有旧索引就先用旧的。
            }
        }
        if let entries { return entries }

        let decoder = JSONDecoder()
        let parsed = try Data(contentsOf: indexFile).split(separator: UInt8(ascii: "\n")).compactMap { line -> Entry? in
            guard let line = try? decoder.decode(IndexLine.self, from: line) else { return nil }
            func values(_ key: String) -> [String] { line.metadata.first { $0.key == key }?.values ?? [] }
            let titles = values("musicName")
            return Entry(titles: titles, foldedTitles: titles.map(TrackMatching.fold), artists: values("artists"), file: line.rawLyricFile)
        }
        entries = parsed
        return parsed
    }
}
