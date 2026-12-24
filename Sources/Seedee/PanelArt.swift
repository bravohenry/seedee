import AppKit
import CoreText
import LyricsOverlay

/// 画好的一块，连同它在控件里的位置。
struct Sprite {
    var image: CGImage?
    var frame: CGRect
}

/// 主面板上每个零件的样子。数值来自设计线程的 `panel.md`，单位是设计稿上的点，原点在左上角，y 向下。
/// 深色模式是灰色面板，浅色模式是白色面板，排版一样，颜色和光影各有一套。
/// 每个零件按最后显示的像素画成一张图存起来，之后只移动、旋转和淡入淡出。
@MainActor
final class PanelArt {
    enum Tone { case black, gray, blue }
    enum Face: Hashable {
        case icon(String)
        /// 居中的一个词，中文靠左。
        case word(String)
        /// 靠左上的“A文”。
        case sample
    }
    enum KeyState: Hashable { case normal, hovered, pressed, disabled }

    static let size = CGSize(width: 440, height: 600)
    static let discFrame = CGRect(x: 138, y: 66, width: 284, height: 284)
    private static let discCenter = CGPoint(x: 142, y: 142)

    /// 设计稿上的一点是多少像素。
    let scale: CGFloat
    let isDark: Bool
    let isEnglish: Bool
    private let isTraditional: Bool
    private var isRetina: Bool { scale >= 1.5 }
    /// 受光的细边，总是整数个像素。
    private var hair: CGFloat { snapped(isRetina ? 0.5 : 1) }
    /// 窗和键槽外面一圈黑边。要和细边一样宽，紧贴着它的亮边才不会化开。
    private var gap: CGFloat { isRetina ? hair : 0.5 }
    /// 零件下沿的亮边。
    private var lip: Ink { .white(isDark ? (isRetina ? 0.28 : 0.2) : (isRetina ? 0.8 : 0.7)) }
    /// 字和图标下沿的亮边。
    private var glint: Ink { .white(isDark ? 0.26 : 0.9) }
    private func pick<Value>(dark: Value, light: Value) -> Value { isDark ? dark : light }
    /// 白面板上的影子，略带冷色，比纯黑轻。
    private func dim(_ alpha: CGFloat) -> Ink { Ink(0x17171C, alpha) }
    /// 白面板上凸起的零件投下的影子。灯在上方偏左，零件越高，影子越远、越散、越淡。
    private func fall(_ height: CGFloat) -> [Painter.Shadow] {
        [
            .outer(0.1, 0.4, 0.8, 0, dim(0.26)), .outer(height * 0.14, height * 0.4, height * 0.7, 0, dim(0.14)),
            .outer(height * 0.4, height * 1.15, height * 2.4, -height * 0.25, dim(0.14)),
        ]
    }
    /// 碟一直在转，1 倍屏上也按 2 倍画，边缘才不会抖。
    private var discScale: CGFloat { max(2, scale) }

    private var cache: [String: Sprite] = [:]
    private static var current: PanelArt?

    /// 主面板用的，只为当前的屏幕倍数和深浅留一份，再打开面板时不用重画。
    static func shared(scale: CGFloat, isDark: Bool) -> PanelArt {
        if let current, current.scale == scale, current.isDark == isDark { return current }
        let art = PanelArt(scale: scale, isDark: isDark)
        current = art
        return art
    }

    init(scale: CGFloat, isDark: Bool = true) {
        (self.scale, self.isDark) = (scale, isDark)
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        isEnglish = !language.hasPrefix("zh")
        isTraditional = language.contains("Hant")
    }

    /// 印在面板上的字，与菜单里同名的词译法不同，所以单独一张表。
    static func word(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Panel") }

    private func sprite(_ key: String, _ area: CGRect, scale: CGFloat? = nil, _ draw: (Painter) -> Void) -> Sprite {
        if let known = cache[key] { return known }
        let sprite = render(area, scale: scale ?? self.scale, draw)
        cache[key] = sprite
        return sprite
    }

    /// 四边向外取到整像素，图和屏幕的像素才能一一对上。
    private func render(_ area: CGRect, scale: CGFloat, _ draw: (Painter) -> Void) -> Sprite {
        let pixels = area.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
        let area = pixels.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
        return Sprite(image: Painter.image(area, scale: scale, draw), frame: area)
    }

    /// 挪到最近的整像素。
    func snapped(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
    func snapped(_ point: CGPoint) -> CGPoint { CGPoint(x: snapped(point.x), y: snapped(point.y)) }
    func snapped(_ rect: CGRect) -> CGRect {
        let (x, y) = (snapped(rect.minX), snapped(rect.minY))
        return CGRect(x: x, y: y, width: snapped(rect.maxX) - x, height: snapped(rect.maxY) - y)
    }

    // MARK: 颗粒

    private static func texture(_ name: String, scale: CGFloat) -> Painter.Fill? {
        let file = name + (scale >= 1.5 ? "@2x.png" : ".png")
        guard let url = Bundle.main.resourceURL?.appending(path: "Panel/\(file)"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return .tile(image)
    }

    private lazy var sand = Self.texture("sand", scale: scale)
    private lazy var darkSand = Self.texture("sand-dark", scale: scale)
    private lazy var discSand = Self.texture("sand-dark", scale: discScale)

    // MARK: 字

    private static let ink = Ink(0x111112)
    private var labelInk: Ink { isRetina ? Self.ink : .black() }

    private func chinese(_ size: CGFloat, light: Bool) -> NSFont {
        let name = (isTraditional ? "PingFangTC-" : "PingFangSC-") + (light ? "Light" : "Regular")
        return NSFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: light ? .light : .regular)
    }

    /// 英文界面里西文用 Geist，汉字仍是苹方。
    private func content(_ size: CGFloat, light: Bool) -> NSFont {
        let chinese = chinese(size, light: light)
        guard isEnglish, let geist = NSFont(name: "Geist-Regular", size: size) else { return chinese }
        return NSFont(descriptor: geist.fontDescriptor.addingAttributes([.cascadeList: [chinese.fontDescriptor]]), size: size) ?? geist
    }

    private var labelStyle: TextStyle {
        isEnglish
            ? TextStyle(font: content(isRetina ? 7 : 8, light: true), lineHeight: 11, tracking: isRetina ? 0.21 : 0.24, ink: labelInk)
            : isRetina
                ? TextStyle(font: chinese(8.5, light: true), lineHeight: 11, tracking: 0.51, ink: labelInk)
                : TextStyle(font: chinese(10, light: false), lineHeight: 12, tracking: 0.3, ink: labelInk)
    }

    private var capStyle: TextStyle {
        isEnglish
            ? TextStyle(font: content(isRetina ? 7 : 8, light: true), lineHeight: 11, tracking: isRetina ? 0.21 : 0.24)
            : isRetina
                ? TextStyle(font: chinese(9, light: true), lineHeight: 11, tracking: 0.54)
                : TextStyle(font: chinese(10, light: false), lineHeight: 12, tracking: 0.6)
    }

    /// 刻进板里的字：光从上面来，下沿有一道亮边。
    private func etch(_ painter: Painter, _ text: String, _ style: TextStyle, at baseline: CGPoint) {
        if isRetina { painter.draw(style.line(text, ink: glint), at: CGPoint(x: baseline.x, y: baseline.y + hair)) }
        painter.draw(style.line(text), at: baseline)
    }

    /// 标签行框的顶边在 `top`，返回基线。
    private func labelBaseline(top: CGFloat) -> CGFloat {
        // 苹方的字在行框里偏高半点，往下补回来。1 倍屏的中文字大一些，要整体上提，保住和灯、键、横线的距离。
        isEnglish ? top + 8 : top + labelStyle.baseline(scale: scale) + (isRetina ? 0.5 : -1)
    }

    func labelWidth(_ text: String) -> CGFloat { TextStyle.width(labelStyle.line(text)) }

    /// 单独成层的标签，可以变淡。
    func label(_ text: String, centeredAt x: CGFloat, top: CGFloat) -> Sprite {
        sprite("label \(text) \(x)", CGRect(x: x - 40, y: top - 4, width: 80, height: 20)) { painter in
            etch(painter, text, labelStyle, at: CGPoint(x: x - labelWidth(text) / 2, y: labelBaseline(top: top)))
        }
    }

    /// 灯和字作为一组，对键的中线居中。返回灯的左边和字的左边。
    func lampLabel(_ text: String, centeredAt x: CGFloat) -> (lamp: CGFloat, text: CGFloat) {
        guard isEnglish else {
            let lamp = x - (12.5 + labelWidth(text)) / 2 + 0.5
            return (lamp, lamp + 12)
        }
        // 从灯的右边到字的墨迹固定 6.5 点。不同字母左边自带的空白不同，所以按墨迹量。
        let bounds = CTLineGetBoundsWithOptions(labelStyle.line(text), .useGlyphPathBounds)
        let lamp = ((x - (12.5 + bounds.width) / 2) / hair).rounded() * hair
        return (lamp, lamp + 12.5 - bounds.minX)
    }

    // MARK: 不会动的底板

    struct Print {
        /// 标签文字和左边或中线的位置。
        var left: [(text: String, x: CGFloat, top: CGFloat)]
        var centered: [(text: String, x: CGFloat, top: CGFloat)]
        /// 读数窗上面的标签，带一道横线。
        var underlined: [(text: String, x: CGFloat, width: CGFloat)]
        var windows: [CGRect]
    }

    func board(_ print: Print) -> Sprite {
        sprite("board", CGRect(origin: .zero, size: Self.size)) { painter in
            painter.box(
                CGRect(origin: .zero, size: Self.size), radius: MainPanelDesign.cornerRadius,
                fills: [
                    .linear(160, pick(
                        dark: [(0, Ink(0xD0CFD3)), (0.26, Ink(0xC0BFC3)), (0.6, Ink(0xACABAE)), (1, Ink(0x9A999B))],
                        light: [(0, Ink(0xFAFAFA)), (0.26, Ink(0xF5F5F5)), (0.6, Ink(0xEEEEEE)), (1, Ink(0xE6E6E6))])), sand,
                ].compactMap(\.self),
                shadows: [
                    .inner(0, 1, 0, 0, .white(0.6)), .inner(1, 0, 0, 0, .white(0.3)),
                    .inner(-1, 0, 0, 0, .black(0.12)), .inner(0, -1, 0, 0, .black(0.2)),
                ])
            for (x, y) in [(4, 23), (23, 23), (4, 43), (23, 43), (398, 23), (417, 23), (398, 43), (417, 43), (4, 124), (417, 124)] {
                washer(painter, CGPoint(x: x, y: y))
            }
            notch(painter, CGRect(x: 362, y: 70, width: 56, height: 56))
            notch(painter, CGRect(x: 140, y: 292, width: 56, height: 56))
            for window in print.windows {
                painter.box(window, fills: [.color(.black())], shadows: [.outer(0, 0, 0, gap, .black(0.55)), .outer(0, hair, 0, gap, lip)])
            }
            for (text, x, top) in print.left { etch(painter, text, labelStyle, at: CGPoint(x: x, y: labelBaseline(top: top))) }
            for (text, x, top) in print.centered {
                etch(painter, text, labelStyle, at: CGPoint(x: x - labelWidth(text) / 2, y: labelBaseline(top: top)))
            }
            for (text, x, width) in print.underlined {
                let baseline = isEnglish ? 397 : labelBaseline(top: 387.5)
                etch(painter, text, labelStyle, at: CGPoint(x: x, y: baseline))
                painter.fill(CGRect(x: x, y: 400 - snapped(1), width: width, height: snapped(1)), .color(Ink(0x161617, 0.8)))
                painter.fill(CGRect(x: x, y: 400, width: width, height: hair), .color(lip))
            }
        }
    }

    private func washer(_ painter: Painter, _ origin: CGPoint) {
        let cast: [Painter.Shadow] = isDark ? [.outer(0.5, 1, 0.5, 0, .black(0.26)), .outer(1.5, 2.5, 3, 0, .black(0.2))] : fall(1.4)
        let hole: [Painter.Shadow] = isDark
            ? [.inner(1, 1.5, 1.5, 0, .black(0.45)), .outer(0, 0, 0, 0.5, .black(0.22))]
            : [.inner(0.4, 1.3, 1.5, 0, dim(0.4)), .outer(0, 0, 0, 0.5, dim(0.18)), .outer(0.1, 0.5, 0, 0.4, .white(0.8))]
        painter.box(
            CGRect(origin: origin, size: CGSize(width: 12, height: 12)), radius: 6,
            fills: [.linear(150, [(0, Ink(0xF4F3F5)), (0.45, Ink(0xD6D5D8)), (1, Ink(0xAAA9AC))])],
            shadows: [.inner(-0.5, -0.5, 0.5, 0, .black(0.18)), .outer(0, 0, 0, 0.5, .black(0.12))] + cast)
        painter.box(
            CGRect(x: origin.x + 2.75, y: origin.y + 2.75, width: 6.5, height: 6.5), radius: 3.25,
            fills: [.linear(150, [(0, Ink(0x6C6B6E)), (1, Ink(0x949396))])],
            shadows: hole)
    }

    /// 碟下面压出的圆坑，方便手指扣住碟沿。
    private func notch(_ painter: Painter, _ rect: CGRect) {
        let center = CGPoint(x: Self.discFrame.midX, y: Self.discFrame.midY)
        func fade(_ stops: [(radius: CGFloat, alpha: CGFloat)]) -> [(CGFloat, Ink)] { stops.map { ($0.radius / 149, Ink.black($0.alpha)) } }
        // 碟沿贴着坑底的短影，和碟顺着光投到坑底的长影。
        let contact = fade(pick(
            dark: [(0, 0.3), (142, 0.3), (144.5, 0.14), (147, 0.05), (149, 0)],
            light: [(0, 0.18), (142, 0.18), (144.5, 0.08), (147, 0.03), (149, 0)]))
        let cast = fade(pick(
            dark: [(0, 0.2), (136, 0.2), (140, 0.12), (144, 0.05), (149, 0)],
            light: [(0, 0.1), (132, 0.1), (138, 0.06), (144, 0.02), (149, 0)]))
        let shift = pick(dark: CGPoint(x: 9, y: 18), light: CGPoint(x: 6, y: 17))
        let fills: [Painter.Fill?] = [
            .linear(150, pick(
                dark: [(0, Ink(0x7C7B7E)), (0.5, Ink(0x9A999C)), (1, Ink(0xADACAF))],
                light: [(0, Ink(0xCACACC)), (0.5, Ink(0xDCDCDD)), (1, Ink(0xECECED))])),
            .radial(center, radius: 149, contact),
            .radial(CGPoint(x: center.x + shift.x, y: center.y + shift.y), radius: 149, cast),
            sand,
        ]
        let shadows: [Painter.Shadow] = isDark
            ? [
                .inner(0, 0, 0, 0.5, .black(0.5)), .inner(1.5, 2, 1, 0, .black(0.36)), .inner(0, 3, 2, 0, .black(0.42)),
                .inner(5, 8, 10, 0, .black(0.42)), .inner(-1, -1.5, 0, 0, .white(0.85)),
            ]
            : [
                .inner(0, 0, 0, 0.4, dim(0.16)), .inner(0.4, 1.1, 1.2, 0, dim(0.34)), .inner(1.8, 5, 9, 0, dim(0.26)),
                .outer(0.2, 0.7, 0, 0, lip),
            ]
        painter.box(rect, radius: 28, fills: fills.compactMap(\.self), shadows: shadows)
    }

    // MARK: 键

    /// 键帽在槽里的位置。灰面板上右下多露一点黑槽，当作键的影子；白面板的槽是浅色的，四边露得一样宽，正好是整像素。
    private func capRect(side: CGFloat) -> CGRect {
        if isDark { return CGRect(x: 1, y: 1, width: side - 2.5, height: side - 3) }
        let inset = snapped(1.5)
        return CGRect(x: 0, y: 0, width: snapped(side), height: snapped(side)).insetBy(dx: inset, dy: inset)
    }

    func slot(_ tone: Tone, isSmall: Bool, isPressed: Bool) -> Sprite {
        let side: CGFloat = isSmall ? 30 : 40
        guard isDark else { return lightSlot(tone, side: side, isPressed: isPressed) }
        return sprite("slot \(isSmall) \(isPressed)", CGRect(x: -10, y: -10, width: side + 24, height: side + 24)) { painter in
            painter.box(
                CGRect(x: 0, y: 0, width: side, height: side), radius: 0.5, fills: [.color(Ink(0x050505))],
                shadows: [.outer(0, 0, 0, gap, .black(0.6)), .outer(0, hair, 0, gap, lip)] + (isPressed
                    ? [.outer(1, 1.5, 1.5, 0, .black(0.22)), .outer(1.5, 3, 4, -1, .black(0.2))]
                    : [.outer(2, 2.5, 2, 0, .black(0.36)), .outer(3.5, 5, 6, -1, .black(0.34))]))
        }
    }

    /// 白键的槽是浅灰，深色键的槽是深灰，都是上沿暗、下沿亮。
    private func lightSlot(_ tone: Tone, side: CGFloat, isPressed: Bool) -> Sprite {
        let isWhite = tone == .gray
        return sprite("slot \(isWhite) \(side) \(isPressed)", CGRect(x: -14, y: -14, width: side + 36, height: side + 40)) { painter in
            let slot = CGRect(x: 0, y: 0, width: snapped(side), height: snapped(side))
            let shades: [(CGFloat, Ink)] = isWhite
                ? [(0, Ink(0x86868A)), (0.1, Ink(0xAEAEB1)), (1, Ink(0xD2D2D4))]
                : [(0, Ink(0x121213)), (0.15, Ink(0x242426)), (1, Ink(0x3C3C3F))]
            let edges: [Painter.Shadow] = [
                .inner(0.3, 1, 1, 0, dim(0.4)), .outer(0, 0, 0, gap, dim(isWhite ? 0.14 : 0.22)), .outer(0, hair, 0, gap, lip),
            ]
            painter.box(slot, radius: 0.5, fills: [.linear(180, shades)], shadows: edges + fall(isPressed ? 2 : 4.5))
            // 键帽落在槽里的影子，只在槽里看得见。
            painter.clipped(to: CGPath(rect: slot, transform: nil)) {
                painter.box(capRect(side: side), radius: 3, shadows: [.outer(0.1, 0.3, 0.6, 0, dim(0.5)), .outer(0.5, 1.3, 1.8, 0, dim(0.42))])
            }
        }
    }

    func cap(_ tone: Tone, isSmall: Bool, _ face: Face, _ state: KeyState) -> Sprite {
        let side: CGFloat = isSmall ? 30 : 40
        let area = CGRect(x: 0, y: 0, width: side, height: side)
        let key = "cap \(tone) \(isSmall) \(face) "
        guard state != .hovered, state != .pressed else {
            let normal = cap(tone, isSmall: isSmall, face, .normal)
            return sprite(key + "\(state)", area) { painter in
                guard let image = normal.image else { return }
                let factor = state == .hovered ? 1.06 : 0.94
                painter.drawUpright(Self.brightened(image, by: factor) ?? image, in: normal.frame)
            }
        }
        return sprite(key + "\(state)", area) { painter in
            let rect = capRect(side: side)
            // 1 倍屏上右边落在半个像素上会和暗边叠成一条黑线，所以补满一个像素。字和图标仍按原来的宽度摆。
            let shape = snapped(isRetina || !isDark ? rect : CGRect(x: 1, y: 1, width: side - 2, height: side - 3))
            let base = switch tone {
            case .black: Ink(0x1F1E1F)
            case .gray: pick(dark: Ink(0xB2B1B2), light: .white())
            case .blue: Ink(0x142650)
            }
            let isBlack = tone == .black
            let shades: [(CGFloat, Ink)] = [
                (0, base.mixed(0.86, with: .white())), (0.14, base), (isBlack ? 0.88 : 0.72, base),
                (1, base.mixed(isBlack ? 0.92 : tone == .gray && !isDark ? 0.95 : 0.88, with: .black())),
            ]
            let fills = [Painter.Fill.linear(180, shades), tone == .gray ? sand : darkSand].compactMap(\.self)
            painter.box(shape, radius: 3, fills: fills, shadows: edges(tone))
            draw(face, on: painter, rect, tone, base, isSmall: isSmall, isEnabled: state == .normal)
        }
    }

    private func edges(_ tone: Tone) -> [Painter.Shadow] {
        if tone == .black {
            // 高光是柔的，顺着圆角走，不是一条硬线。
            return [
                .inner(0, 1, 1, -0.3, .white(0.3)), .inner(0, 3, 4, -2, .white(0.12)), .inner(1, 0, 1.5, -0.5, .white(0.1)),
                .inner(-1, 0, 1, -0.5, .black(0.4)), .inner(0, -1, 0, 0, Ink(0x090909)), .inner(0, -2, 1.5, -1, Ink(0x090909, 0.7)),
                .outer(0, 0, 0, 0.5, .black(0.5)),
            ]
        }
        let isWhite = tone == .gray && !isDark
        let (light, dark) = isWhite ? (Ink.white(), Ink(0xC6C6C7))
            : tone == .gray ? (Ink(0xE6E5E6), Ink(0x7A797A)) : (Ink(0x4A63A0), Ink(0x060D20))
        return [
            .inner(0, 1, 0, 0, light), .inner(0, 2, 2, -1, light.faded(0.6)), .inner(1, 0, 0, 0, light.faded(0.4)),
            .inner(-1, 0, 0, 0, dark.faded(0.5)), .inner(0, -1, 0, 0, dark), .inner(0, -4, 4, -3, dark),
            .outer(0, 0, 0, 0.5, .black(isWhite ? 0.28 : 0.5)),
        ]
    }

    private func draw(
        _ face: Face, on painter: Painter, _ cap: CGRect, _ tone: Tone, _ base: Ink, isSmall: Bool, isEnabled: Bool
    ) {
        var ink = switch tone {
        case .black: Ink(0xF4F3F1)
        case .gray: isRetina ? Ink(0x121212) : .black()
        case .blue: Ink(0xEEF0F4)
        }
        if !isEnabled { ink = ink.mixed(0.38, with: base) }

        if case .icon(let name) = face {
            // 面板放大 1.25 倍时，12.8 让图标的一格在 1 倍屏上正好一个像素，2 倍屏上两个。
            let size: CGFloat = isSmall && isRetina ? 14 : 12.8
            // 对齐到整像素，线才不会拆成两行灰。
            let origin = isSmall
                ? CGPoint(x: snapped(cap.midX - size / 2), y: snapped(cap.midY - size / 2))
                : CGPoint(x: snapped(cap.midX - 0.5 - size / 2), y: snapped(cap.minY + 6))
            guard let shape = Self.icon(name, lineWidth: isSmall ? 1.25 : 1.2, isRetina: isRetina) else { return }
            func place(_ down: CGFloat) -> CGPath {
                var transform = CGAffineTransform(translationX: origin.x, y: origin.y + down).scaledBy(x: size / 16, y: size / 16)
                return shape.copy(using: &transform) ?? shape
            }
            let box = CGRect(origin: origin, size: CGSize(width: size, height: size))
            guard isEnabled else { return painter.fill(place(0), .color(ink), box) }
            painter.fill(place(hair), .color(.white(tone == .gray ? 0.26 : 0.16)), box)
            // 上暗下亮，像凹进去的印字。
            let band = CGRect(x: box.minX, y: box.minY + size * 3 / 16, width: size, height: size * 10 / 16)
            painter.fill(place(0), .linear(180, tone == .gray ? [(0, .black()), (1, Ink(0x2C2B2D))] : [(0, Ink(0xE4E2E0)), (1, .white())]), band)
            return
        }

        let style = capStyle
        let text: String
        var baseline = CGPoint(x: cap.minX + 5, y: cap.minY + 4 + style.baseline(scale: scale))
        switch face {
        case .word(let word):
            text = word
            if isEnglish { baseline = CGPoint(x: cap.midX - TextStyle.width(style.line(text)) / 2, y: cap.minY + (isRetina ? 11 : 12)) }
        default:
            text = "A文"
            if isEnglish { baseline.y = cap.minY + 12 }
        }
        if isEnabled {
            if tone != .gray {
                painter.draw(style.line(text, ink: .black()), at: CGPoint(x: baseline.x, y: baseline.y - hair))
                painter.draw(style.line(text, ink: .white(0.16)), at: CGPoint(x: baseline.x, y: baseline.y + hair))
            } else if isRetina {
                painter.draw(style.line(text, ink: glint), at: CGPoint(x: baseline.x, y: baseline.y + hair))
            }
        }
        painter.draw(style.line(text, ink: ink), at: baseline)
    }

    /// 归零图标在 1 倍屏上的竖线、底线和圆点。
    private static let zeroLines = (stem: "M8.5 2.5v4", ground: "M3.7 13.5h9.6")
    private static let zeroDot = CGPoint(x: 8.5, y: 10)

    /// 都画在 16 × 16 的框里，线条已经转成轮廓。1 倍屏上有几条线挪了位置，每条正好占一行或一列像素。
    private static func icon(_ name: String, lineWidth: CGFloat, isRetina: Bool) -> CGPath? {
        let lines: CGPath
        var solid: CGPath?
        var width = lineWidth
        switch name {
        case "classic":
            lines = joined(
                CGPath(
                    roundedRect: isRetina ? CGRect(x: 1.5, y: 4, width: 13, height: 8) : CGRect(x: 1.5, y: 3.5, width: 14, height: 9),
                    cornerWidth: 2, cornerHeight: 2, transform: nil),
                svgPath(isRetina ? "M4 7h8M5.5 9.5h5" : "M4.5 6.5h8M6 9.5h5"))
        case "bare": lines = svgPath(isRetina ? "M2 6.5h12M3.5 10h9" : "M2.5 6.5h12M4 9.5h9")
        case "vertical": lines = svgPath(isRetina ? "M11 3v10M8 3v7M5 3v9" : "M11.5 3v10M8.5 3v7M5.5 3v9")
        case "list": (lines, solid) = (svgPath("M3 3.5h7M3 12.5h6M3 6.5h5M3 9.5h8"), svgPath("M12 8l3-1.7v3.4z"))
        case "zero": (lines, solid) = isRetina
            ? (svgPath("M8 2.5v4M3.2 13.5h9.6"), Painter.circle(CGPoint(x: 8, y: 10), 1.8))
            : (svgPath(zeroLines.stem + zeroLines.ground), Painter.circle(zeroDot, 1.8))
        case "ticker":
            let block = isRetina ? CGRect(x: 2.93, y: 5.55, width: 10.14, height: 4.9) : CGRect(x: 3, y: 6, width: 10, height: 5)
            return CGPath(roundedRect: block, cornerWidth: 0.39, cornerHeight: 0.39, transform: nil)
        case "previous": return svgPath(isRetina ? "M13 3.5v9L5.5 8zM3 3.5h1.7v9H3z" : "M13 3v10L5.5 8zM3 3h2v10H3z")
        case "next": return svgPath(isRetina ? "M3 3.5v9L10.5 8zM11.3 3.5h1.7v9h-1.7z" : "M3 3v10L10.5 8zM11 3h2v10h-2z")
        case "play": return svgPath("M4.5 3v10l8.5-5z")
        case "pause": return svgPath(isRetina ? "M4 3h2.8v10H4zM9.2 3H12v10H9.2z" : "M4 3h3v10H4zM9 3h3v10H9z")
        // 这三个和实心的走带图标放在一起，线要粗些。放大 1.5 倍时，横竖线在 1 倍屏上正好占两行或两列像素。
        case "shuffle":
            width = 5 / 3
            lines = svgPath("M1.8 4.17h2.7l5.7 7.5H11.5M1.8 11.67h2.7l5.7-7.5H11.5")
            solid = svgPath("M10.83 1.67l3.34 2.5-3.34 2.5zM10.83 9.17l3.34 2.5-3.34 2.5z")
        case "repeat", "repeat-one":
            width = 5 / 3
            // 单曲循环时，右上角的箭头换成“1”。
            let isOne = name == "repeat-one", loop = CGMutablePath(), end = isOne ? 7.1 : 10.5
            loop.move(to: CGPoint(x: 2.5, y: 7.9))
            loop.addArc(tangent1End: CGPoint(x: 2.5, y: 4.17), tangent2End: CGPoint(x: end, y: 4.17), radius: 2)
            loop.addLine(to: CGPoint(x: end, y: 4.17))
            loop.move(to: CGPoint(x: 13.33, y: isOne ? 9.5 : 7.93))
            loop.addArc(tangent1End: CGPoint(x: 13.33, y: 11.67), tangent2End: CGPoint(x: 5.33, y: 11.67), radius: 2)
            loop.addLine(to: CGPoint(x: 5.33, y: 11.67))
            lines = loop
            let arrow = svgPath("M5.83 9.17l-3.33 2.5 3.33 2.5z")
            solid = joined(arrow, svgPath(isOne ? "M9.17 1.75L10.83 .83H12.5V6.67H10.83V3L9.17 3.4z" : "M10 1.67l3.33 2.5-3.33 2.5z"))
        case "minus": lines = svgPath("M3.5 8h9")
        case "plus": lines = svgPath("M3.5 8h9M8 3.5v9")
        case "check": lines = svgPath("m3.5 8.5 3 3 6-7")
        default: return nil
        }
        // 轮廓会互相重叠，先合成一个形状，渐变和亮边才不会叠出接缝。
        let stroked = lines.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10).normalized(using: .winding)
        return solid.map { stroked.union($0) } ?? stroked
    }

    private static func joined(_ paths: CGPath...) -> CGPath {
        let all = CGMutablePath()
        paths.forEach { all.addPath($0) }
        return all
    }

    /// 同 CSS 的 `brightness()`。
    private static func brightened(_ image: CGImage, by factor: Double) -> CGImage? {
        mapped(image) { pixel in
            for channel in 0..<3 { pixel[channel] = UInt8(min(Double(pixel[3]), Double(pixel[channel]) * factor)) }
        }
    }

    private static func mapped(_ image: CGImage, _ change: (UnsafeMutablePointer<UInt8>) -> Void) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: Painter.colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for index in 0..<image.width * image.height { change(pixels + index * 4) }
        return context.makeImage()
    }

    // MARK: 点字对齐的工具条

    enum BarTone {
        case dark, slower, faster, zero, done
        fileprivate var inks: (top: Ink, bottom: Ink, icon: Ink) {
            let (white, black) = (Ink(0xF2F1EF), Ink(0x191817))
            return switch self {
            case .dark: (Ink(0x343436), Ink(0x29292B), white)
            case .slower: (Ink(0x5B636B), Ink(0x4B525A), white)
            case .faster: (Ink(0x7D858C), Ink(0x6B737A), white)
            case .zero: (Ink(0xA9AFB3), Ink(0x979DA1), black)
            case .done: (Ink(0xDEDBD7), Ink(0xCBC7C3), black)
            }
        }
    }

    /// 工具条的外壳，四周留 `AlignBar.outset` 放影子。
    func barCase(size: CGSize) -> Sprite {
        let rect = CGRect(origin: .zero, size: size)
        return sprite("bar", rect.insetBy(dx: -AlignBar.outset, dy: -AlignBar.outset)) { painter in
            painter.box(rect, radius: 6, fills: [.color(Ink(0x0C0C0D))], shadows: [
                .inner(hair, hair, 0, 0, .white(0.28)), .outer(0, 0, 0, 0.5, .black(0.8)), .outer(3, 6, 8, 0, .black(0.22)),
                .outer(8, 18, 28, -4, .black(0.34)),
            ])
        }
    }

    func barTile(_ tone: BarTone) -> Sprite {
        sprite("tile \(tone)", CGRect(x: 0, y: 0, width: 40, height: 40)) { painter in
            painter.box(
                CGRect(x: 0, y: 0, width: 40, height: 40), radius: 1.5,
                fills: [.linear(135, [(0, tone.inks.top), (1, tone.inks.bottom)]), tone == .dark ? darkSand : sand].compactMap(\.self),
                shadows: [.inner(hair, hair, 0, 0, .white(0.16))])
        }
    }

    func barCap(_ tone: BarTone, _ icon: String, _ state: KeyState) -> Sprite {
        let area = CGRect(x: 0, y: 0, width: 40, height: 40)
        let key = "bar cap \(tone) \(icon) "
        if state == .hovered || state == .pressed {
            let normal = barCap(tone, icon, .normal)
            return sprite(key + "\(state)", area) { painter in
                guard let image = normal.image else { return }
                let isPressed = state == .pressed
                // 按下时缩到 97%，往右下沉一点。
                let rect = isPressed ? area.insetBy(dx: 0.6, dy: 0.6).offsetBy(dx: 0.5, dy: 1) : area
                painter.drawUpright(Self.brightened(image, by: isPressed ? 0.85 : 1.15) ?? image, in: rect)
            }
        }
        return sprite(key + "\(state)", area) { painter in
            let (top, bottom, ink) = tone.inks
            painter.box(
                CGRect(x: 4, y: 4, width: 32, height: 32), radius: 16,
                fills: [.linear(135, [(0, top.mixed(0.88, with: .white())), (0.6, bottom)])],
                shadows: [
                    .inner(1, 1, 1, 0, .white(0.2)), .inner(-1, -1, 1, 0, .black(0.3)), .outer(1.5, 2.5, 3, 0, .black(0.55)),
                    .outer(0, 0, 0, 0.5, .black(0.5)),
                ])
            guard let shape = Self.icon(icon, lineWidth: 1.2, isRetina: isRetina) else { return }
            var transform = CGAffineTransform(translationX: 12, y: 12)
            painter.fill(shape.copy(using: &transform) ?? shape, .color(state == .disabled ? ink.mixed(0.38, with: bottom) : ink), area)
        }
    }

    // MARK: 灯、旋钮、拨杆

    func lamp(isOn: Bool) -> Sprite {
        sprite("lamp \(isOn)", CGRect(x: -1, y: -1, width: 8, height: 8)) { painter in
            let edge: [Painter.Shadow] = isDark
                ? [.outer(0.5, 0.5, 0, 0, .white(0.55)), .outer(-0.3, -0.3, 0, 0, .black(0.18))]
                : [.outer(0.2, 0.6, 0, 0, .white(0.9)), .outer(-0.1, -0.3, 0, 0, dim(0.16))]
            painter.box(
                CGRect(x: 0, y: 0, width: 6, height: 6), radius: 3,
                fills: [.radial(CGPoint(x: 3.72, y: 3.96), radius: 5.43, isOn
                    ? [(0, Ink(0xFF5A36)), (0.6, Ink(0xF2341A)), (1, Ink(0xD42A10))]
                    : [(0, Ink(0x626164)), (0.7, Ink(0x444345)), (1, Ink(0x3A393B))])],
                shadows: [.inner(0.8, 0.8, 1, 0, isOn ? Ink(0x6E0A00, 0.55) : .black(0.6))] + edge)
        }
    }

    var knobBowl: Sprite {
        sprite("bowl", CGRect(x: 0, y: 0, width: 40, height: 40).insetBy(dx: isDark ? 0 : -2, dy: isDark ? 0 : -2)) { painter in
            let hollow: [Painter.Shadow] = isDark
                ? [
                    .inner(0, 0, 0, 0.5, .black(0.45)), .inner(1, 1.5, 1, 0, .black(0.22)), .inner(2, 4, 6, 0, .black(0.18)),
                    .inner(-1, -1, 0, 0, .white(0.55)),
                ]
                : [
                    .inner(0, 0, 0, 0.4, dim(0.2)), .inner(0.3, 1, 1, 0, dim(0.26)), .inner(1.5, 4.2, 8, 0, dim(0.18)),
                    .outer(0.2, 0.7, 0, 0, lip),
                ]
            let cast: [Painter.Shadow] = isDark
                ? [.outer(1, 2, 2, 0, .black(0.4)), .outer(3, 6, 6, 0, .black(0.3)), .outer(6, 10, 10, 0, .black(0.16))]
                : fall(6)
            painter.box(
                CGRect(x: 0, y: 0, width: 40, height: 40), radius: 20,
                fills: [
                    .radial(CGPoint(x: 20.8, y: 21.6), radius: 18.4, pick(
                        dark: [(0, Ink(0x8B8A8D)), (0.42, Ink(0x8B8A8D)), (0.72, Ink(0xA09FA2)), (0.97, Ink(0xB6B5B8))],
                        light: [(0, Ink(0xB2B2B4)), (0.42, Ink(0xB2B2B4)), (0.72, Ink(0xC8C8CA)), (0.97, Ink(0xDBDBDC))])), sand,
                ].compactMap(\.self),
                shadows: hollow)
            painter.box(
                CGRect(x: 10.4, y: 10.4, width: 19.2, height: 19.2), radius: 9.6,
                fills: [.linear(170, [(0, Ink(0x6A696A)), (0.45, Ink(0x565556)), (1, Ink(0x4B4A4B))])],
                shadows: [
                    .inner(0, 1, 0, 0, .white(0.22)), .inner(0, -1, 1, 0, .black(0.3)), .outer(0, 0, 0, 0.5, .black(0.55)),
                ] + cast)
        }
    }

    /// 音量旋钮外面的一圈刻度，从左下到右下 270 度，十根，正上方不放，免得挨着标签。两头长一点。
    var volumeScale: Sprite {
        let thickness: CGFloat = isRetina ? 0.6 : 1
        return sprite("volume scale", CGRect(x: -8, y: -8, width: 56, height: 56)) { painter in
            for step in 0...9 {
                let angle = (CGFloat(step) * 30 - 225) * .pi / 180, end: CGFloat = step % 9 == 0 ? 25.6 : 24.6
                func mark(_ down: CGFloat) -> CGPath {
                    let line = CGMutablePath()
                    line.move(to: CGPoint(x: 20 + 22.4 * cos(angle), y: 20 + 22.4 * sin(angle) + down))
                    line.addLine(to: CGPoint(x: 20 + end * cos(angle), y: 20 + end * sin(angle) + down))
                    return line.copy(strokingWithWidth: thickness, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
                }
                let box = CGRect(x: -8, y: -8, width: 56, height: 56)
                if isRetina { painter.fill(mark(hair), .color(glint), box) }
                painter.fill(mark(0), .color(labelInk.faded(0.8)), box)
            }
        }
    }

    /// 只有这个点跟着转。
    var knobPointer: Sprite {
        sprite("pointer", CGRect(x: 0, y: 0, width: 40, height: 40)) { painter in
            painter.box(CGRect(x: 19.2, y: 12.8, width: 1.6, height: 1.6), radius: 0.8, fills: [.color(Ink(0xE9E8E6))])
        }
    }

    func switchSlot(isOn: Bool) -> Sprite {
        sprite("switch \(isOn)", CGRect(x: -2, y: -2, width: 44, height: 24)) { painter in
            let shade = Ink(0x0E0301)
            painter.box(
                CGRect(x: 0, y: 0, width: 40, height: 20), radius: 0.5,
                fills: [
                    // 槽里被橙色拨杆映红，离它越近越亮。
                    .radial(CGPoint(x: isOn ? 31.2 : 8.8, y: 18), radius: 32, [
                        (0, Ink(0xD23A0C)), (0.4, Ink(0xAC260A)), (0.72, Ink(0x5C1306)), (0.95, Ink(0x2A0804)),
                    ]),
                    .linear(180, [(0, shade.faded(0.9)), (0.35, shade.faded(0.3)), (0.6, shade.faded(0))]),
                ],
                shadows: [
                    .inner(0, 1.5, 1.5, 0, .black(0.8)), .inner(1, 0, 0, 0, Ink(0xA5A0A0, 0.55)), .inner(-1, 0, 0, 0, Ink(0xB9B4B4, 0.65)),
                    .outer(0, 0, 0, 0.5, .black(0.6)), isDark ? .outer(0, 1, 0, 0.25, .white(0.6)) : .outer(0, hair, 0, 0.5, lip),
                ])
        }
    }

    var switchLever: Sprite {
        sprite("lever", CGRect(x: -16, y: -8, width: 52, height: 56)) { painter in
            let cast: [Painter.Shadow] = isDark
                ? [
                    .inner(0, -1, 0, 0, Ink(0x781804, 0.6)), .outer(0, 0, 0, 0.5, Ink(0x460C00, 0.7)), .outer(0, 3, 2, 0, .black(0.6)),
                    .outer(1, 7, 6, 0, .black(0.55)), .outer(2, 11, 10, -2, .black(0.35)),
                ]
                : [
                    .inner(-0.1, -0.8, 1, 0, Ink(0x781804, 0.6)), .outer(0, 0, 0, 0.5, Ink(0x460C00, 0.7)),
                    .outer(0.4, 1.4, 1.6, 0, .black(0.5)), .outer(1.4, 4, 6, -1, .black(0.26)),
                ]
            painter.box(
                CGRect(x: 0, y: 0, width: 17, height: 16), radius: 2.5,
                fills: [.linear(180, [(0, Ink(0xF6905E)), (0.09, Ink(0xE8440F)), (0.86, Ink(0xE63C0D)), (1, Ink(0xB02C0A))])],
                shadows: [.inner(0, 1, 0, 0, Ink(0xFFAF82, 0.55))] + cast)
        }
    }

    /// 窗沿的影子，盖在数码管上面。
    func windowShade(width: CGFloat) -> Sprite {
        sprite("shade \(width)", CGRect(x: 0, y: 0, width: width, height: PanelTube.height)) { painter in
            painter.box(CGRect(x: 0, y: 0, width: width, height: PanelTube.height), shadows: [.inner(0, 1, 2, 0, .black(0.8))])
        }
    }

    // MARK: 碟

    enum DiscFace: Equatable {
        /// 没印的光碟，等封面时用。
        case silver
        /// 播放器没有给封面。
        case blue
        case cover(CGImage)
    }

    var discShadow: Sprite {
        sprite("disc shadow", CGRect(x: -20, y: -10, width: 344, height: 350)) { painter in
            painter.box(CGRect(x: 0, y: 0, width: 284, height: 284), radius: 142, shadows: isDark
                ? [
                    .outer(0, 0, 0, 0.5, .black(0.22)), .outer(1, 2, 3, 0, .black(0.18)), .outer(4, 8, 12, 0, .black(0.3)),
                    .outer(14, 26, 40, -6, .black(0.26)),
                ]
                : [
                    .outer(0, 0, 0, 0.5, dim(0.16)), .outer(0.4, 1.2, 2, 0, dim(0.2)), .outer(2.2, 6, 11, -1, dim(0.15)),
                    .outer(5.5, 16, 32, -7, dim(0.15)),
                ])
        }
    }

    func disc(_ face: DiscFace) -> Sprite {
        let area = CGRect(x: -1, y: -1, width: 286, height: 286)
        guard case .cover(let cover) = face else {
            return sprite("disc \(face == .blue)", area, scale: discScale) { discFace($0, face, cover: nil) }
        }
        // 封面各不相同，不留在缓存里。
        return render(area, scale: discScale) { discFace($0, face, cover: Self.printed(cover, scale: discScale)) }
    }

    private func discFace(_ painter: Painter, _ face: DiscFace, cover: CGImage?) {
        let (center, whole) = (Self.discCenter, CGRect(x: 0, y: 0, width: 284, height: 284))
        let printed = CGRect(x: 4, y: 4, width: 276, height: 276)
        // 外圈是透明塑料，透出底下的板。
        let rim = CGMutablePath()
        rim.addPath(Painter.circle(center, 142))
        rim.addPath(Painter.circle(center, 138))
        painter.fill(rim, .color(pick(dark: Ink(0x3C3A38, 0.45), light: Ink(0xC6C6CA, 0.92))), whole)
        painter.clipped(to: Painter.circle(center, 138.15)) {
            if let cover {
                painter.context.interpolationQuality = .high
                painter.drawUpright(cover, in: printed)
            } else if face == .blue {
                painter.fill(whole, .radial(CGPoint(x: 107.9, y: 90.9), radius: 261, [
                    (0, Ink(0x22437A)), (0.55, Ink(0x1C3A68)), (1, Ink(0x18325C)),
                ]))
                if let discSand { painter.fill(whole, discSand) }
            } else {
                painter.fill(whole, .radial(center, radius: 201, [(0, Ink(0xC3C2C7)), (1, Ink(0xB1B0B6))]))
            }
        }
        if cover != nil { painter.box(printed, radius: 138, shadows: [.inner(0, 0, 0, 0.5, .black(0.2))]) }
        // 压盘
        painter.box(
            CGRect(x: 98, y: 98, width: 88, height: 88), radius: 44,
            fills: [.radial(center, radius: 44, [(0, Ink(0x1C1B1C)), (0.7, Ink(0x161516)), (1, Ink(0x111111))])],
            shadows: [.outer(0, 0, 0, 0.5, .black())])
        ringText(painter, Self.word("转动碟片找位置"), from: 0.14)
        ringText(painter, Self.word("一圈十二秒"), from: 0.64)
        for degrees in [90.0, 210, 330] {
            let angle = degrees * .pi / 180
            let stud = CGPoint(x: center.x + 14.1 * cos(angle), y: center.y + 14.1 * sin(angle))
            let shape = Painter.circle(stud, 2.55)
            painter.fill(shape, .radial(CGPoint(x: stud.x - 0.61, y: stud.y - 0.82), radius: 3.6, [
                (0, Ink(0xF4F2F0)), (0.22, Ink(0x9A9897)), (0.6, Ink(0x2A2929)), (1, Ink(0x111111)),
            ]), shape.boundingBox)
            painter.ring(stud, 2.55, width: 0.44, [(0, .black())])
        }
    }

    /// 沿半径 29 的圆顺时针排字，从正左方算起。
    private func ringText(_ painter: Painter, _ text: String, from start: CGFloat) {
        let radius: CGFloat = 29
        let style = TextStyle(
            font: isEnglish ? content(5.3, light: true) : chinese(5.8, light: true), lineHeight: 8, tracking: isEnglish ? 0.53 : 0.8,
            ink: Ink(0xD3D1CE))
        var travelled = start * 2 * .pi * radius
        for character in text {
            let line = style.line(String(character)), width = TextStyle.width(line)
            let angle = .pi + (travelled + width / 2) / radius
            painter.context.saveGState()
            painter.context.translateBy(x: Self.discCenter.x + radius * cos(angle), y: Self.discCenter.y + radius * sin(angle))
            painter.context.rotate(by: angle + .pi / 2)
            painter.draw(line, at: CGPoint(x: -width / 2, y: 0))
            painter.context.restoreGState()
            travelled += width
        }
    }

    /// 居中取方，再调成印在碟上的样子：饱和度 70%，亮度 98%，对比度 92%。
    private static func printed(_ cover: CGImage, scale: CGFloat) -> CGImage? {
        let side = min(cover.width, cover.height)
        let square = CGRect(x: (cover.width - side) / 2, y: (cover.height - side) / 2, width: side, height: side)
        let pixels = CGFloat(276) * scale
        guard let cropped = cover.cropping(to: square), let context = CGContext(
            data: nil, width: Int(pixels), height: Int(pixels), bitsPerComponent: 8, bytesPerRow: 0, space: Painter.colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return context.makeImage().flatMap { image in
            mapped(image) { pixel in
                let (red, green, blue) = (Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
                let gray = (0.213 * red + 0.715 * green + 0.072 * blue) * 0.3
                for (channel, value) in [red, green, blue].enumerated() {
                    pixel[channel] = UInt8(min(max(((gray + value * 0.7) * 0.98 - 127.5) * 0.92 + 127.5, 0), 255))
                }
            }
        }
    }

    /// 印刷区里、压盘外的一圈，光只落在这里。
    private static let shineRing: CGPath = joined(Painter.circle(discCenter, 135), Painter.circle(discCenter, 60.5))
    private static let shineBox = CGRect(x: 7, y: 7, width: 270, height: 270)

    /// 不转的光，分三层：淡光、光碟的亮扇、印刷面反光连同碟边和压盘台阶。
    var discSheen: Sprite {
        sprite("sheen", CGRect(x: 0, y: 0, width: 284, height: 284)) { painter in
            painter.fill(Self.shineRing, .linear(140, [(0, .white(0.08)), (0.4, .white(0)), (0.62, .black(0)), (1, .black(0.14))]), Self.shineBox)
        }
    }

    var discFan: Sprite {
        sprite("fan", CGRect(x: 0, y: 0, width: 284, height: 284)) { painter in
            let shades: [(CGFloat, Ink)] = [
                (0, .white(0.8)), (16, .white(0.12)), (42, .black(0.1)), (70, .white(0.16)), (104, .black(0.16)), (146, .white(0)),
                (164, .white(0.1)), (180, .white(0.6)), (196, .white(0.1)), (226, .black(0.14)), (262, .white(0.14)), (306, .black(0.1)),
                (344, .white(0.12)), (360, .white(0.8)),
            ]
            painter.fill(Self.shineRing, .conic(from: -26, shades.map { ($0.0 / 360, $0.1) }), Self.shineBox)
        }
    }

    var discLight: Sprite {
        sprite("light", CGRect(x: 0, y: 0, width: 284, height: 284)) { painter in
            let whole = CGRect(x: 0, y: 0, width: 284, height: 284)
            let glints: [(CGFloat, Ink)] = [
                (0, .white(0.32)), (42, .white(0)), (90, .black(0.14)), (138, .white(0)), (180, .white(0.2)), (222, .white(0)),
                (270, .black(0.14)), (318, .white(0)), (360, .white(0.32)),
            ]
            painter.fill(Self.shineRing, .conic(from: -26, glints.map { ($0.0 / 360, $0.1.faded(0.2)) }), Self.shineBox)
            let edge = Self.joined(Painter.circle(Self.discCenter, 142), Painter.circle(Self.discCenter, 140))
            let shades: [CGFloat] = isDark
                ? [0.5, 0.42, 0.36, 0.56, 0.66, 0.16, 0.1, 0.03, 0.5]
                : [0.16, 0.24, 0.34, 0.44, 0.42, 0.24, 0.1, 0.03, 0.16]
            painter.fill(edge, .conic(from: 0, shades.enumerated().map { (CGFloat($0) / 8, Ink(0x141314, $1)) }), whole)

            // 压盘的台阶。以碟心为原点。
            painter.context.translateBy(x: 142, y: 142)
            let gap = Self.joined(Painter.circle(CGPoint(x: 1, y: 1.2), 47.8), Painter.circle(.zero, 44))
            painter.fill(gap, .linear(135, [(0, .white(0.25)), (0.5, .white(0)), (0.5, .black(0)), (1, .black(0.24))]), gap.boundingBoxOfPath)
            painter.ring(CGPoint(x: 1, y: 1.2), 47.8, width: 0.6, [(0, .white(0.02)), (0.55, .white(0.1)), (0.8, .white(0.5)), (1, .white(0.3))])
            painter.ring(CGPoint(x: 1, y: 1.2), 48.3, width: 0.4, [(0, .black(0.4))])
            painter.ring(.zero, 44.2, width: 0.5, [(0, .white(0.16))])
            // 颜色和透明度分开混合，从白到黑中间是灰的，右下才不会太黑。
            var separate = painter
            separate.isPremultiplied = false
            for radius in [34.0, 23] {
                separate.ring(.zero, radius, width: 0.7, [(0, .white(0.22)), (0.5, .white(0.04)), (1, .black(0.7))])
                painter.ring(.zero, radius - 0.6, width: 0.5, [(0, .black(0.6))])
            }
            let spindle = Painter.circle(.zero, 4.2)
            painter.fill(spindle, .radial(CGPoint(x: -0.84, y: -1.18), radius: 5.9, [
                (0, Ink(0xBDBBB9)), (0.3, Ink(0x4A4948)), (1, Ink(0x121212)),
            ]), spindle.boundingBox)
            painter.ring(.zero, 4.2, width: 0.6, [(0, .black())])
            painter.fill(Painter.circle(.zero, 1.2), .color(Ink(0x0A0A0A)), CGRect(x: -2, y: -2, width: 4, height: 4))
        }
    }

    /// 蓝碟上的两行小字。
    func discPrint(total: String?) -> Sprite {
        let area = CGRect(x: 145, y: 50, width: 100, height: 34)
        let style = TextStyle(
            font: isEnglish ? content(7, light: true) : chinese(8, light: true), lineHeight: isEnglish ? 11.2 : 12.8,
            tracking: isEnglish ? 0 : 0.32, ink: Ink(0xEBF0F8, 0.92))
        return render(area, scale: scale) { painter in
            for (index, text) in ["Seedee", total.map { "\(Self.word("全长")) \($0)" }].compactMap(\.self).enumerated() {
                painter.draw(style.line(text), at: CGPoint(x: 149, y: 54 + CGFloat(index) * style.lineHeight + style.baseline(scale: scale)))
            }
        }
    }

    // MARK: 歌名

    /// 歌名最多两行，歌手和歌词状态各一行。
    func title(_ title: String, artist: String, status: String) -> Sprite {
        let (area, width) = (CGRect(x: 16, y: 64, width: 144, height: 84), CGFloat(136))
        let smallSize: CGFloat = isRetina ? 8.5 : 10
        let titleStyle = TextStyle(font: titleFont(title), lineHeight: 14, tracking: 0.33, ink: Self.ink)
        let artistStyle = TextStyle(
            font: content(smallSize, light: isRetina), lineHeight: 13, tracking: isRetina ? 0.51 : 0.6, ink: labelInk)
        let statusStyle = TextStyle(
            font: isEnglish ? content(isRetina ? 7 : 8, light: true) : chinese(smallSize, light: isRetina), lineHeight: 13,
            tracking: isEnglish ? 0 : isRetina ? 0.51 : 0.6, ink: Ink(0x3E3E41))
        return render(area, scale: scale) { painter in
            let rows = Self.rows(title, titleStyle, width: width)
            // 两行时上移，第三行才不会贴着左边的垫圈。
            var top: CGFloat = rows.count > 1 ? 64 : 68
            @MainActor func add(_ text: String, _ style: TextStyle) {
                etch(painter, text, style, at: CGPoint(x: 20, y: top + style.baseline(scale: scale)))
                top += style.lineHeight
            }
            for row in rows { add(row, titleStyle) }
            top += 3
            if !artist.isEmpty { add(Self.truncated(artist, artistStyle, width: width), artistStyle) }
            if !status.isEmpty { add(status, statusStyle) }
        }
    }

    /// 日文汉字和中文字形不同。
    private func titleFont(_ title: String) -> NSFont {
        let isJapanese = title.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
        return isJapanese ? NSFont(name: "HiraginoSans-W3", size: 11) ?? content(11, light: false) : content(11, light: false)
    }

    /// 放不下一行时折成长度接近的两行，再放不下就截断。
    private static func rows(_ text: String, _ style: TextStyle, width: CGFloat) -> [String] {
        let line = style.line(text)
        guard TextStyle.width(line) > width else { return [text] }
        let string = text as NSString
        let typesetter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: style.font, .tracking: style.tracking]))
        func split(at limit: CGFloat) -> Int { max(1, CTTypesetterSuggestLineBreak(typesetter, 0, Double(limit))) }
        func fits(_ first: Int) -> Bool { TextStyle.width(style.line(string.substring(from: first))) <= width }
        let first = stride(from: TextStyle.width(line) / 2, to: width, by: 2).lazy.map(split).first(where: fits) ?? split(at: width)
        return [string.substring(to: first), string.substring(from: first)]
            .map { truncated($0.trimmingCharacters(in: .whitespaces), style, width: width) }
    }

    private static func truncated(_ text: String, _ style: TextStyle, width: CGFloat) -> String {
        guard TextStyle.width(style.line(text)) > width else { return text }
        var text = text
        while !text.isEmpty, TextStyle.width(style.line(text + "…")) > width { text.removeLast() }
        return text.trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// 字体、行高和字距，与 CSS 的行框对应。
struct TextStyle {
    var font: NSFont
    var lineHeight: CGFloat
    /// 额外的字距。不用 `.kern`，它会关掉字体自带的字偶距。
    var tracking: CGFloat = 0
    var ink = Ink(0x111112)

    func line(_ text: String, ink: Ink? = nil) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: font, .tracking: tracking, .foregroundColor: NSColor(cgColor: (ink ?? self.ink).cg) ?? .black,
        ]))
    }

    static func width(_ line: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }

    /// 行框顶边到基线的距离。
    func baseline(scale: CGFloat) -> CGFloat {
        let (ascent, descent) = ((font.ascender * scale).rounded() / scale, (-font.descender * scale).rounded() / scale)
        return (lineHeight - ascent - descent) / 2 + ascent
    }
}
