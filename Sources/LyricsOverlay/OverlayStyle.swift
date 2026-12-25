import AppKit

/// 可存进设置里的颜色。
public struct StyleColor: Codable, Hashable, Sendable {
    public var red, green, blue, alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
    }

    public var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }

    /// 盖在另一种颜色上，两层合成一种。
    func over(_ under: StyleColor) -> StyleColor {
        let rest = under.alpha * (1 - alpha), total = alpha + rest
        guard total > 0 else { return self }
        func mix(_ top: Double, _ bottom: Double) -> Double { (top * alpha + bottom * rest) / total }
        return StyleColor(red: mix(red, under.red), green: mix(green, under.green), blue: mix(blue, under.blue), alpha: total)
    }
}

/// 从封面取的颜色。
public struct LyricsAccent: Hashable, Sendable {
    /// 经典和列表里唱过的字，光晕是深色的，衬出字来。
    public var sung, glow: StyleColor
    /// 跑马灯是黑底上的发光字，离不开亮的光晕，所以另取一组。
    public var tickerSung, tickerGlow: StyleColor
    /// 染在经典和列表的底板上。
    public var plate: StyleColor

    public init(sung: StyleColor, glow: StyleColor, tickerSung: StyleColor, tickerGlow: StyleColor, plate: StyleColor) {
        (self.sung, self.glow, self.tickerSung, self.tickerGlow, self.plate) = (sung, glow, tickerSung, tickerGlow, plate)
    }
}

/// 桌面歌词的外观和行为。默认值来自 LyricsX，字体换成 Geist。
public struct OverlayStyle: Codable, Hashable, Sendable {
    public var mode = LyricsMode.classic
    /// 字体的 PostScript 名称。
    public var fontName = "Geist-Regular"
    /// `fontName` 里没有的字用它显示，主要是汉字和假名。空字符串表示由系统挑选。
    public var fallbackFontName = ""
    public var fontSize = 24.0
    public var textColor = StyleColor(red: 1, green: 1, blue: 1)
    public var sungColor = StyleColor(red: 0.199, green: 1, blue: 0.866)
    public var glowColor = StyleColor(red: 0, green: 1, blue: 0.833)
    /// 唱过的字和光晕改用封面的颜色。封面没有明显的颜色时，仍用上面两种。
    public var followsArtwork = true
    public var plateColor = StyleColor(red: 0, green: 0, blue: 0, alpha: 0.604)
    // 下面三项只用于经典模式。
    /// 不要底板，改给字描一圈深边，在浅色背景上也看得清。
    public var isBare = false
    public var isSingleLine = false
    public var isVertical = false
    /// 优先显示译文，没有译文时才是下一句。歌词库里的译文多数只有中文，所以常用语言里有中文才默认打开，与界面用什么语言无关。
    public var prefersTranslation = Locale.preferredLanguages.contains { $0.hasPrefix("zh") || $0.hasPrefix("yue") }
    public var showsFurigana = false
    public var hidesWhenPaused = true
    public var hidesUnderMouse = true
    public var isHiddenFromCapture = false

    public init() {}

    public var showsTranslation: Bool { prefersTranslation && !(mode == .classic && isSingleLine) }
    /// 窄而高，给主界面让路时只能让到旁边。
    var isTall: Bool { mode == .list || (mode == .classic && isVertical) }

    /// 换上从封面取的颜色。
    func tinted(by accent: LyricsAccent?) -> OverlayStyle {
        guard let accent else { return self }
        var style = self
        (style.sungColor, style.glowColor) = mode == .ticker ? (accent.tickerSung, accent.tickerGlow) : (accent.sung, accent.glow)
        return style
    }

    func font(size: CGFloat) -> NSFont {
        let font = NSFont(name: fontName, size: size) ?? .systemFont(ofSize: size)
        guard !fallbackFontName.isEmpty else { return font }
        let descriptor = font.fontDescriptor.addingAttributes([
            .cascadeList: [NSFontDescriptor(name: fallbackFontName, size: size)],
        ])
        return NSFont(descriptor: descriptor, size: size) ?? font
    }

    /// 深色桌面压暗后几乎全黑，黑底板会融进去，所以主界面打开时换成灰的。
    @MainActor
    func plate(isInSpotlight: Bool, in view: NSView) -> StyleColor {
        guard isInSpotlight, view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua else { return plateColor }
        return StyleColor(red: 58 / 255, green: 60 / 255, blue: 64 / 255, alpha: max(plateColor.alpha, 0.5))
    }
}
