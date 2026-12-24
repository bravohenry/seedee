import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import LyricsCore
import LyricsSources
import NowPlaying
import Observation

/// 当前歌曲的封面。只在主界面打开时读取，平时没有任何工作。
@MainActor
@Observable
final class ArtworkLoader {
    /// 当前这首歌的封面。还没读到或播放器没有给时为空。
    private(set) var image: CGImage?
    /// 等了 2 秒还没有，就当播放器没有给，改为联网找。播放器晚到的仍会换上。
    private(set) var isMissing = false

    /// 主界面打开着。
    @ObservationIgnored var isWanted = false {
        didSet {
            guard isWanted != oldValue else { return }
            if isWanted {
                load()
            } else {
                task?.cancel()
                patience?.cancel()
            }
        }
    }

    @ObservationIgnored private var track: Track?
    @ObservationIgnored private var changedAt = ContinuousClock.now
    /// `image` 对应的原图摘要。
    @ObservationIgnored private var digest: SHA256.Digest?
    /// 上一首的封面，用来认出系统还没来得及换掉的旧图。
    @ObservationIgnored private var previous: (digest: SHA256.Digest, album: String)?
    @ObservationIgnored private var isSettled = false
    /// 这首歌已经联网找过。
    @ObservationIgnored private var isSearched = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var patience: Task<Void, Never>?
    private let delays: [Duration]
    private let fetch: () async -> NowPlayingArtwork?
    private let search: @Sendable (Track) async -> Data?

    /// 封面常比歌名晚到，所以按 `delays` 多试几次。
    init(
        delays: [Duration] = [.zero, .milliseconds(300), .milliseconds(700), .seconds(1), .seconds(2)],
        search: @escaping @Sendable (Track) async -> Data? = ArtworkSearch.artwork,
        fetch: @escaping () async -> NowPlayingArtwork?
    ) {
        self.delays = delays
        self.search = search
        self.fetch = fetch
    }

    func trackChanged(to new: Track?) {
        guard new != track else { return }
        if let digest {
            previous = (digest, track?.album ?? "")
        } else if ContinuousClock.now - changedAt > .seconds(5) {
            // 上一首放了很久却没读过封面，再往前的那张已经不能用来比较。
            previous = nil
        }
        // 同一张专辑的封面先留着，读到不同的再换。别的情况宁可空一会儿，也不把上一首的封面留在新歌上。
        if track?.album.isEmpty != false || new?.album != track?.album {
            image = nil
            digest = nil
            isMissing = false
        }
        track = new
        changedAt = .now
        isSettled = false
        isSearched = false
        if isWanted { load() }
    }

    private func load() {
        task?.cancel()
        patience?.cancel()
        guard let track, !isSettled else { return }
        if image == nil, !isSearched {
            patience = Task {
                if !isMissing { try? await Task.sleep(for: .seconds(2)) }
                guard !Task.isCancelled, image == nil else { return }
                isMissing = true
                let data = await search(track)
                guard !Task.isCancelled else { return }
                isSearched = true
                guard let data, let found = await Self.decode(data), !Task.isCancelled, image == nil else { return }
                (image, isMissing) = (found, false)
            }
        }
        // 刚切歌时，系统会先把新歌名和旧专辑、旧封面放在一起，约半秒后才换对。
        let isFresh = ContinuousClock.now - changedAt < .seconds(5)
        task = Task {
            for (attempt, delay) in delays.enumerated() {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                let artwork = await fetch()
                guard !Task.isCancelled else { return }
                guard let artwork, artwork.track == track, let data = artwork.data else { continue }

                let digest = SHA256.hash(data: data)
                let isRepeat = digest == previous?.digest
                let isSameAlbum = !track.album.isEmpty && track.album == previous?.album
                let isKnownNew = previous != nil && !isRepeat
                // 分不清新旧的先等一秒。不同专辑却是同一张图，要一直不变才相信它。
                let isPlausible = (previous == nil || isSameAlbum) && ContinuousClock.now - changedAt >= .seconds(1)
                guard isKnownNew || !isFresh || isPlausible || attempt == delays.count - 1 else { continue }
                if digest != self.digest {
                    let image = await Self.decode(data)
                    guard !Task.isCancelled else { return }
                    guard let image else { continue }
                    (self.image, self.digest, isMissing) = (image, digest, false)
                }
                // 确定不是旧图就不再看，否则看完剩下几次，封面可能还会换。
                if isKnownNew || !isFresh { break }
            }
            isSettled = image != nil
        }
    }

    /// 原图可能有几千像素宽，只留显示需要的大小。
    private nonisolated static func decode(_ data: Data) async -> CGImage? {
        await Task.detached {
            CGImageSourceCreateWithData(data as CFData, nil).flatMap {
                CGImageSourceCreateThumbnailAtIndex($0, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 640,
                ] as CFDictionary)
            }
        }.value
    }
}
