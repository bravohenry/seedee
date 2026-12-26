// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Seedee",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.0.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        // 纯逻辑：歌词模型、解析、播放时钟、匹配。不依赖 AppKit，也不联网。
        .target(name: "LyricsCore", dependencies: ["Yams"]),
        // 歌词从哪来：本地文件、缓存、LRCLIB、AMLL TTML DB。
        .target(name: "LyricsSources", dependencies: ["LyricsCore"]),
        // 系统正在播放什么。
        .target(name: "NowPlaying", dependencies: ["LyricsCore"]),
        // 悬浮窗与外观。换设计时只替换这里的 LyricsStage 实现。
        .target(name: "LyricsOverlay", dependencies: ["LyricsCore"]),
        .executableTarget(
            name: "Seedee",
            dependencies: ["LyricsCore", "LyricsSources", "NowPlaying", "LyricsOverlay", .product(name: "Sparkle", package: "Sparkle")]
        ),
        .testTarget(name: "LyricsCoreTests", dependencies: ["LyricsCore"]),
        .testTarget(name: "LyricsSourcesTests", dependencies: ["LyricsSources"]),
    ]
)
