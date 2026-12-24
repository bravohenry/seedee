import Foundation
import LyricsCore

/// 播放器没有给封面时，到 Apple 公开的 iTunes 搜索接口找一张。
public enum ArtworkSearch {
    private struct Answer: Decodable {
        var results: [Song]
        struct Song: Decodable { var trackName, artistName, collectionName, artworkUrl100: String? }
    }

    /// 图片文件的内容。没有找到或没有联网时为空。
    public static func artwork(for track: Track) async -> Data? {
        guard !track.artist.isEmpty, let answer = try? await HTTP.json(Answer.self, HTTP.url("https://itunes.apple.com/search", [
            "term": TrackQuery(track: track, duration: nil).keywords, "entity": "song", "limit": "10", "country": store(for: track),
        ])) else { return nil }
        let songs = answer.results.filter {
            TrackMatching.score(track, duration: nil, titles: [$0.trackName ?? ""], artists: [$0.artistName ?? ""], candidateDuration: nil) != nil
        }
        let album = TrackMatching.fold(track.album)
        let song = songs.first { !album.isEmpty && TrackMatching.fold($0.collectionName ?? "") == album } ?? songs.first
        // 接口只给 100 点见方的小图，同一地址换个尺寸就是大图。
        guard let address = song?.artworkUrl100?.replacing("100x100bb", with: "640x640bb"), let url = URL(string: address) else { return nil }
        return try? await HTTP.get(url)?.data
    }

    /// 各地商店收的歌和写法不同，中国大陆的商店查不到结果。
    private static func store(for track: Track) -> String {
        let scalars = (track.title + track.artist).unicodeScalars
        if scalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "jp" }
        return scalars.contains(where: \.properties.isIdeographic) ? "tw" : "us"
    }
}
