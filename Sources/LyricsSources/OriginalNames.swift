import Foundation
import LyricsCore

/// Apple Music 按商店所在的地区显示歌名和歌手：美区把田馥甄的《小幸运》写成 "A Little Happiness"、"Hebe Tien"，
/// 中文歌词库里查不到。这里用 Apple 公开的 iTunes 接口换回原来的写法。
enum OriginalNames {
    private struct Answer: Decodable {
        var results: [Song]
        struct Song: Decodable { var trackId: Int; var trackName, artistName: String; var trackTimeMillis: Double? }
    }

    /// 同一首歌在当地的写法，可能有几种。不是译名时返回空。
    static func tracks(for query: TrackQuery) async -> [Track] {
        guard TrackMatching.isLatin(query.track.artist) else { return [] }
        // 同一首歌常有好几个编号，各地上架的不一样。美区没有上架时到香港找，那里的华语歌最全。
        var ids: [String] = []
        for country in ["us", "hk"] where ids.isEmpty {
            ids = await songs("search", ["term": query.keywords, "entity": "song", "limit": "20", "country": country, "lang": "en_us"]).filter {
                TrackMatching.score(
                    query.track, duration: query.duration, titles: [$0.trackName], artists: [$0.artistName],
                    candidateDuration: $0.trackTimeMillis.map { $0 / 1000 }) != nil
            }.prefix(5).map { String($0.trackId) }
        }
        guard !ids.isEmpty else { return [] }

        let id = ids.joined(separator: ",")
        let stores = [("tw", "zh_tw"), ("hk", "zh_hk"), ("jp", "ja_jp"), ("kr", "ko_kr")]
        let localized = await withTaskGroup(of: (Int, [Answer.Song]).self) { group in
            for (index, store) in stores.enumerated() {
                group.addTask { (index, await songs("lookup", ["id": id, "country": store.0, "lang": store.1])) }
            }
            return await group.reduce(into: [[Answer.Song]](repeating: [], count: stores.count)) { $0[$1.0] = $1.1 }
        }
        return localized.flatMap(\.self).reduce(into: []) { tracks, song in
            let track = Track(title: song.trackName, artist: song.artistName, album: query.track.album)
            let isKnown = ([query.track] + tracks).contains {
                TrackMatching.fold($0.title) == TrackMatching.fold(track.title) && TrackMatching.fold($0.artist) == TrackMatching.fold(track.artist)
            }
            if !isKnown { tracks.append(track) }
        }
    }

    private static func songs(_ path: String, _ parameters: KeyValuePairs<String, String>) async -> [Answer.Song] {
        (try? await HTTP.json(Answer.self, HTTP.url("https://itunes.apple.com/\(path)", parameters)))??.results ?? []
    }
}
