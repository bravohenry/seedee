import Foundation
import LyricsCore

/// 网易云音乐网页用的接口，没有公开文档。中文歌的逐字歌词和外语歌的中文译文比别处全。
struct NetEaseSource: LyricsSource {
    private struct Search: Decodable {
        var result: Page?
        struct Page: Decodable { var songs: [Song]? }
    }
    private struct Song: Decodable {
        var id: Int
        var name: String
        var ar: [Artist]
        /// 毫秒。
        var dt: Double
        /// 译名和别名。
        var tns, alia: [String]?
        struct Artist: Decodable {
            var name: String?
            /// 译名和别名，"告五人"的是 "Accusefive"。
            var tns, alias: [String]?
        }
    }
    private struct Answer: Decodable {
        /// `yrc` 是逐字的，`ytlrc` 是按它的时间写的译文。
        var lrc, tlyric, yrc, ytlrc: Text?
        struct Text: Decodable { var lyric: String? }

        func parse() -> Lyrics? {
            func parse(_ text: Text?, as format: LyricsFormat) -> Lyrics? { text?.lyric.flatMap(format.parse) }
            if let lyrics = parse(yrc, as: .yrc) {
                return (parse(ytlrc, as: .lrc) ?? parse(tlyric, as: .lrc)).map(lyrics.translated) ?? lyrics
            }
            guard let lyrics = parse(lrc, as: .lrc) else { return nil }
            return parse(tlyric, as: .lrc).map(lyrics.translated) ?? lyrics
        }
    }

    func candidates(for query: TrackQuery, scope: SearchScope) async throws -> [FoundLyrics] {
        try await emptyIfUnreadable {
            let songs = try await query.firstMatches { keywords in
                let search = try await HTTP.json(Search.self, HTTP.url("https://music.163.com/api/cloudsearch/pc", [
                    "s": keywords, "type": "1", "limit": scope == .anything ? "8" : "20",
                ]))
                return (search?.result?.songs ?? []).compactMap { song -> (song: Song, artists: [String], match: Double)? in
                    let artists = song.ar.compactMap(\.name)
                    return query.match(
                        titles: [song.name] + (song.tns ?? []) + (song.alia ?? []),
                        artists: artists + song.ar.flatMap { ($0.tns ?? []) + ($0.alias ?? []) }, duration: song.dt / 1000, scope: scope
                    ).map { (song, artists, $0) }
                }
            }.sorted { $0.match > $1.match }.prefix(scope == .anything ? 8 : 3)

            return try await fetchAll(songs) { song, artists, match in
                let answer = try await HTTP.json(Answer.self, HTTP.url("https://music.163.com/api/song/lyric/v1", [
                    "id": String(song.id), "cp": "false", "tv": "0", "lv": "0", "rv": "0", "kv": "0", "yv": "0", "ytv": "0", "yrv": "0",
                ]))
                return answer?.parse().map {
                    FoundLyrics(
                        lyrics: $0, source: "网易云音乐", title: song.name, artist: artists.joined(separator: " / "),
                        duration: song.dt / 1000, match: match)
                }
            }
        }
    }
}
