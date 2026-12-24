import Foundation
import LyricsCore

/// https://lrclib.net —— 开放、免密钥，条款允许第三方应用接入。
struct LRCLIBSource: LyricsSource {
    /// OpenCC 词典所在的目录。
    var dictionaries: URL?

    private struct Record: Decodable {
        var trackName: String
        var artistName: String
        var duration: Double?
        var instrumental, hasWordSync: Bool?
        var syncedLyrics: String?
        var lyricsfile: String?

        /// 只解析需要的那一种：逐字只存在于 lyricsfile 里。
        func parse() -> Lyrics? {
            if hasWordSync == true, let lyricsfile, let lyrics = LyricsFormat.lyricsfile.parse(lyricsfile) { return lyrics }
            // 和别家的写法统一，上层靠它认出纯音乐。
            return (instrumental == true ? "[00:00.00]纯音乐，请欣赏" : syncedLyrics).flatMap(LyricsFormat.lrc.parse)
        }
    }

    func candidates(for query: TrackQuery, scope: SearchScope) async throws -> [FoundLyrics] {
        // 它要求每个词都出现，歌名后面的附加说明和合作歌手常常对不上。
        let plain = query.wordings.last!
        for wording in plain == query.track ? [plain] : [query.track, plain] {
            let found = try await search(wording, for: query, scope: scope)
            guard found.isEmpty else { return found }
        }
        // LRCLIB 不通简繁，有些歌的同步歌词只登记在另一种写法下。
        guard let other = otherScript(of: plain) else { return [] }
        return try await search(other, for: query, scope: scope)
    }

    /// 简体换成繁体，繁体换成简体。很少用到，所以词典用完就放掉。
    private func otherScript(of track: Track) -> Track? {
        guard let dictionaries, (track.title + track.artist).unicodeScalars.contains(where: \.properties.isIdeographic) else { return nil }
        for direction in [ChineseConverter.Direction.simplified, .traditional] {
            guard let converter = try? ChineseConverter(direction, directory: dictionaries) else { continue }
            let converted = Track(title: converter.convert(track.title), artist: converter.convert(track.artist), album: track.album)
            if converted != track { return converted }
        }
        return nil
    }

    /// `track` 是这次用来查询的写法，`query` 是正在播放的歌。
    private func search(_ track: Track, for query: TrackQuery, scope: SearchScope) async throws -> [FoundLyrics] {
        let url = HTTP.url("https://lrclib.net/api/search", scope == .matching
            ? ["track_name": track.title, "artist_name": track.artist]
            : ["q": "\(track.title) \(track.artist)".trimmingCharacters(in: .whitespaces)])
        let records = try await HTTP.json([Record].self, url) ?? []
        let found = matches(in: records, for: query, scope: scope)
        // 一次最多给 20 条。热门歌的副本常常占满，时长不同的那一版挤不进来，要按时长单独取。
        guard found.isEmpty, records.count >= 20, scope == .matching, let duration = query.duration else { return found }
        let exact = try await HTTP.json(Record.self, HTTP.url("https://lrclib.net/api/get", [
            "track_name": track.title, "artist_name": track.artist, "duration": String(Int(duration.rounded())),
        ]))
        return matches(in: exact.map { [$0] } ?? [], for: query, scope: scope)
    }

    private func matches(in records: [Record], for query: TrackQuery, scope: SearchScope) -> [FoundLyrics] {
        records.compactMap { record in
            guard let match = query.match(titles: [record.trackName], artists: [record.artistName], duration: record.duration, scope: scope),
                  let lyrics = record.parse() else { return nil }
            return FoundLyrics(
                lyrics: lyrics, source: "LRCLIB", title: record.trackName, artist: record.artistName,
                duration: record.duration, match: match)
        }
    }
}
