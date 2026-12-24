import Foundation
import LyricsCore

/// QQ 音乐网页用的接口，没有公开文档。只有逐行时间，但有些歌（例如周杰伦的）网易云没有。
struct QQMusicSource: LyricsSource {
    private struct Suggestions: Decodable {
        var data: Groups?
        struct Groups: Decodable { var song: Group? }
        struct Group: Decodable { var itemlist: [Item]? }
        struct Item: Decodable { var mid: String }
    }
    private struct Details: Decodable { var data: [Song]? }
    private struct Song: Decodable {
        var mid, name: String
        /// 秒。
        var interval: Double
        var singer: [Singer]
        struct Singer: Decodable { var name: String }
    }
    private struct Answer: Decodable { var lyric, trans: String? }

    func candidates(for query: TrackQuery, scope: SearchScope) async throws -> [FoundLyrics] {
        try await emptyIfUnreadable {
            // 这是搜索框的联想，只有几条，也不带时长，时长要再问一次。
            let songs = try await query.firstMatches { keywords -> [(song: Song, match: Double)] in
                let suggestions = try await HTTP.json(Suggestions.self, HTTP.url(
                    "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg", ["key": keywords, "format": "json"]))
                let ids = (suggestions?.data?.song?.itemlist ?? []).map(\.mid)
                guard !ids.isEmpty else { return [] }
                let details = try await HTTP.json(Details.self, HTTP.url(
                    "https://c.y.qq.com/v8/fcg-bin/fcg_play_single_song.fcg", ["songmid": ids.joined(separator: ","), "format": "json"]))
                return (details?.data ?? []).compactMap { song in
                    query.match(titles: [song.name], artists: song.singer.map(\.name), duration: song.interval, scope: scope).map { (song, $0) }
                }
            }

            return try await fetchAll(songs) { song, match in
                let url = HTTP.url("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg", ["songmid": song.mid, "format": "json", "nobase64": "1"])
                // 不带来源页会被拒绝。
                let answer = try await HTTP.json(Answer.self, url, headers: ["Referer": "https://y.qq.com/"])
                guard let lyrics = answer?.lyric.flatMap(LyricsFormat.lrc.parse) else { return nil }
                return FoundLyrics(
                    lyrics: answer?.trans.flatMap(LyricsFormat.lrc.parse).map(lyrics.translated) ?? lyrics, source: "QQ 音乐",
                    title: song.name, artist: song.singer.map(\.name).joined(separator: " / "), duration: song.interval, match: match)
            }
        }
    }
}
