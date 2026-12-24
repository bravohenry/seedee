import AppKit
import LyricsCore
import LyricsOverlay
import LyricsSources
import Observation

struct Settings: Codable, Equatable {
    enum Chinese: String, Codable, CaseIterable { case original, simplified, traditional }

    var showsDesktopLyrics = true
    var showsMenuBarLyrics = false
    var overlay = OverlayStyle()
    /// 所有歌共用的提前量，例如补偿蓝牙耳机的延迟。单曲的提前量另外记。
    var globalOffset = 0.0
    var hidesCredits = true
    var filterRules: [String] = []
    /// 看常用语言里排最前的那种中文，与界面用什么语言无关。
    var chinese = Locale.preferredLanguages.first { $0.hasPrefix("zh") || $0.hasPrefix("yue") }.map { $0.contains("Hant") || $0.contains("-HK") || $0.contains("-TW") } == true
        ? Chinese.traditional : .original
    /// 只跟随这个播放器。空字符串表示谁在播放就跟谁。
    var player = ""
    /// 没有播放器在运行时收起菜单栏图标。
    var hidesWithoutPlayer = false
    /// 空字符串表示默认位置。
    var lyricsFolder = ""
    var readsLyricsBesideAudio = false
    var writesToMusic = false
    var writesTranslationToMusic = false
    var isLyricsWindowPinned = false
    /// 主界面的操作音效。
    var playsSounds = true
    /// 百分比。
    var soundVolume = 80.0
    var shortcuts: [ShortcutAction: Shortcut] = [:]

    var userDirectory: URL {
        lyricsFolder.isEmpty ? LyricsLibrary.defaultUserDirectory : URL(filePath: lyricsFolder, directoryHint: .isDirectory)
    }
}

@MainActor
@Observable
final class SettingsStore {
    var value: Settings {
        didSet {
            guard value != oldValue else { return }
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Self.key) }
            onChange?(oldValue, value)
        }
    }
    @ObservationIgnored var onChange: ((_ old: Settings, _ new: Settings) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "settings"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        value = defaults.data(forKey: Self.key).flatMap(Self.decode) ?? Settings()
    }

    /// 以后新增设置项时，旧数据里没有的键用默认值补上，其余保留。
    private static func decode(_ data: Data) -> Settings? {
        func merge(_ base: [String: Any], _ saved: [String: Any]) -> [String: Any] {
            base.merging(saved) { old, new in
                if let old = old as? [String: Any], let new = new as? [String: Any] { merge(old, new) } else { new }
            }
        }
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings())) as? [String: Any],
              let merged = try? JSONSerialization.data(withJSONObject: merge(base, saved)) else { return nil }
        return try? JSONDecoder().decode(Settings.self, from: merged)
    }
}
