import Foundation
import LyricsCore

/// 用户对一首歌的决定。一首歌只有一个，所以"选定了这份"和"不要显示"不会同时成立。
enum TrackDecision: Codable, Equatable {
    /// 用户亲自挑的或导入的，不再自动更换。
    case chosen(FoundLyrics)
    case hidden
    /// 用户说过不对的那些歌词的 `id`，自动查找时跳过。
    case rejected(Set<String>)
}

/// 每首歌一个文件，写入是原子的，应用中途退出也不会弄坏别的歌。
struct TrackDecisions {
    private let directory: URL
    private var albumsFile: URL { directory.appending(path: "hidden-albums.json") }

    init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    subscript(track: Track) -> TrackDecision? {
        (try? Data(contentsOf: file(for: track))).flatMap { try? JSONDecoder().decode(TrackDecision.self, from: $0) }
    }

    func set(_ decision: TrackDecision?, for track: Track) throws {
        let file = file(for: track)
        if let decision {
            try JSONEncoder().encode(decision).write(to: file, options: .atomic)
        } else if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    func isAlbumHidden(_ track: Track) -> Bool { !track.album.isEmpty && hiddenAlbums.contains(Self.album(of: track)) }

    func setAlbumHidden(_ isHidden: Bool, of track: Track) throws {
        guard !track.album.isEmpty else { return }
        var albums = hiddenAlbums
        if isHidden { albums.insert(Self.album(of: track)) } else { albums.remove(Self.album(of: track)) }
        try JSONEncoder().encode(albums).write(to: albumsFile, options: .atomic)
    }

    private var hiddenAlbums: Set<String> {
        (try? Data(contentsOf: albumsFile)).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
    }

    /// 不带歌手：合辑里每首歌的歌手不同。
    private static func album(of track: Track) -> String { track.album.lowercased() }

    private func file(for track: Track) -> URL {
        directory.appending(path: digest([track.title, track.artist, track.album].joined(separator: "\n")) + ".json")
    }
}
