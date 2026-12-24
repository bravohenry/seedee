import CryptoKit
import Foundation
import LyricsCore

public struct TrackQuery: Hashable, Sendable {
    public var track: Track
    public var duration: TimeInterval?

    public init(track: Track, duration: TimeInterval?) {
        self.track = track
        self.duration = duration
    }

    /// 歌词库里的一条记录与这首歌的吻合程度，nil 表示不要。`titles` 和 `artists` 可以带上译名和别名。
    /// 手动搜索时，对不上但名字相近的也留下，给 0。
    func match(titles: [String], artists: [String], duration candidateDuration: TimeInterval?, scope: SearchScope) -> Double? {
        TrackMatching.score(track, duration: duration, titles: titles, artists: artists, candidateDuration: candidateDuration)
            ?? (scope == .anything && TrackMatching.isPlausible(track, titles: titles, artists: artists) ? 0 : nil)
    }

    /// 依次拿去搜的写法。各家写现场说明和合作歌手的方式不同，第一种搜不到时，只留歌名和第一位歌手再搜。
    /// 搜到的仍然和原来的歌名、歌手比对，不会因此放宽。
    var wordings: [Track] {
        let full = Track(title: TrackMatching.searchTitle(of: track), artist: track.artist, album: track.album)
        let short = Track(title: TrackMatching.mainTitle(of: track), artist: TrackMatching.firstArtist(of: track), album: track.album)
        return full == short ? [full] : [full, short]
    }

    var keywords: String { Self.keywords(wordings[0]) }

    /// 逐个写法去搜，有对得上的就停。
    func firstMatches<Song>(_ search: (_ keywords: String) async throws -> [Song]) async throws -> [Song] {
        for wording in wordings {
            let songs = try await search(Self.keywords(wording))
            if !songs.isEmpty { return songs }
        }
        return []
    }

    private static func keywords(_ track: Track) -> String { "\(track.title) \(track.artist)".trimmingCharacters(in: .whitespaces) }
}

public struct FoundLyrics: Codable, Hashable, Sendable {
    public var lyrics: Lyrics
    /// 显示给用户看的来源名。
    public var source: String
    /// 歌词库里登记的歌名、歌手和时长，可能与正在播放的写法不同。
    public var title: String
    public var artist: String
    public var duration: TimeInterval?
    /// 与正在播放的歌的吻合程度，0...1。0 表示只是名字相近，不会自动采用。
    public var match: Double

    public init(
        lyrics: Lyrics, source: String, title: String, artist: String, duration: TimeInterval? = nil, match: Double
    ) {
        self.lyrics = lyrics
        self.source = source
        self.title = title
        self.artist = artist
        self.duration = duration
        self.match = match
    }

    /// 逐字的更好，有译文的也好一点。八成的字有时间就算逐字，再细也看不出区别。
    var richness: Double {
        0.3 * min(1, lyrics.wordTiming / 0.8) + (lyrics.lines.contains { $0.translation != nil } ? 0.05 : 0)
    }

    /// 只有制作人员名单或"纯音乐，请欣赏"，没有一句歌词。
    var isInstrumental: Bool { LyricsFilter(track: Track(title: title, artist: artist))(lyrics) == nil }

    /// 由歌词内容决定，不同来源的同一份歌词相同。
    public var id: String { digest(lyrics.lrcx(title: "", artist: "")) }
}

func digest(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
}

public enum SearchScope: Sendable {
    /// 自动查找：只要确认是同一首歌的。
    case matching
    /// 用户手动搜索：名字相近的都列出来，由用户自己挑。
    case anything
}

public protocol LyricsSource: Sendable {
    /// 没有结果返回空数组；网络或服务出错时抛出，好让调用方重试。
    func candidates(for query: TrackQuery, scope: SearchScope) async throws -> [FoundLyrics]
}

struct HTTPError: Error { var status: Int }

/// 没有公开文档的接口随时会改。它的答复看不懂时当作没有歌词，否则找不到歌词的歌会一直显示"连接失败"。断网仍然抛出。
func emptyIfUnreadable(_ search: () async throws -> [FoundLyrics]) async throws -> [FoundLyrics] {
    do { return try await search() } catch is HTTPError, is DecodingError { return [] }
}

/// 同时取几首歌的歌词正文，没有的跳过。
func fetchAll<Song: Sendable>(
    _ songs: some Sequence<Song>, _ fetch: @escaping @Sendable (Song) async throws -> FoundLyrics?
) async throws -> [FoundLyrics] {
    try await withThrowingTaskGroup(of: FoundLyrics?.self) { group in
        for song in songs { group.addTask { try await fetch(song) } }
        return try await group.reduce(into: []) { if let found = $1 { $0.append(found) } }
    }
}

enum HTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        // LRCLIB 要求客户端表明身份。
        configuration.httpAdditionalHeaders = ["User-Agent": "Seedee/0.1 (https://github.com/bravohenry/seedee)"]
        return URLSession(configuration: configuration)
    }()

    static func url(_ address: String, _ query: KeyValuePairs<String, String>) -> URL {
        var components = URLComponents(string: address)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        // URLComponents 不转义 "+"，服务端会把它当成空格。
        components.percentEncodedQuery = components.percentEncodedQuery?.replacing("+", with: "%2B")
        return components.url!
    }

    static func json<Answer: Decodable>(_ type: Answer.Type, _ url: URL, headers: [String: String] = [:]) async throws -> Answer? {
        try await get(url, headers: headers).map { try JSONDecoder().decode(type, from: $0.data) }
    }

    /// 404 和 304 返回 nil。
    static func get(_ url: URL, headers: [String: String] = [:]) async throws -> (data: Data, response: HTTPURLResponse)? {
        var request = URLRequest(url: url)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        switch response.statusCode {
        case 200: return (data, response)
        case 304, 404: return nil
        default: throw HTTPError(status: response.statusCode)
        }
    }
}
