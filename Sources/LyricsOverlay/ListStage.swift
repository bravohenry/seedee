import AppKit
import LyricsCore

/// 列表模式：整首歌词在固定大小的底板里滚动，点一句就跳过去。不躲鼠标，暂停也不收起。
@MainActor
final class ListStage: LyricsStage {
    static let size = CGSize(width: 340, height: 404)
    private static let headerHeight: CGFloat = 44
    private static let side: CGFloat = 20
    /// 起步快，慢慢停下。
    private static var settle: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1) }

    private struct Item {
        /// 整行宽，连同上下留白。鼠标指着时变亮的就是它。
        var row: CALayer
        var line: KaraokeLine
        /// 在 `roll` 里的上下边，y 向上，第一句的顶边是 0。
        var frame: CGRect
    }

    let view: NSView = StageView()
    /// 底板总是占满窗口。
    var anchor = CGPoint.zero
    private(set) var contentFrame = CGRect.zero

    var isInSpotlight = false {
        didSet {
            guard isInSpotlight != oldValue else { return }
            withoutActions { paintGlass(duration: 0.25) }
        }
    }
    var isAligning = false {
        didSet { withoutActions { plate.borderWidth = isAligning ? 1 : 0 } }
    }

    private let style: OverlayStyle
    private let fontSize: CGFloat
    private let glass: GlassPlate
    private var accent: LyricsAccent?
    private let plate = CALayer(), viewport = CALayer(), roll = CALayer()
    private let title = CATextLayer(), artist = CATextLayer(), notice = CATextLayer()
    private var items: [Item] = []
    private var frame = LyricsFrame()
    /// 列表里现在是哪份歌词。
    private var lyrics: Lyrics?
    private var current: Int?
    private var hovered: Int?
    private var scale: CGFloat = 0

    init(style: OverlayStyle) {
        self.style = style
        fontSize = min(max(style.fontSize * 0.6, 14), 24).rounded()
        let bounds = CGRect(origin: .zero, size: Self.size)
        plate.frame = bounds
        plate.cornerRadius = 12
        plate.masksToBounds = true
        plate.borderColor = CGColor(gray: 1, alpha: 0.6)
        plate.opacity = 0
        glass = GlassPlate(in: view, under: plate, cornerRadius: plate.cornerRadius)
        paintGlass()
        glass.move(to: bounds, duration: 0, isAnimated: false)

        viewport.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height - Self.headerHeight)
        let fade = CAGradientLayer()
        fade.frame = viewport.bounds
        fade.colors = [CGColor.clear, CGColor.black, CGColor.black, CGColor.clear]
        fade.locations = [0, 0.22, 0.78, 1]
        viewport.mask = fade
        viewport.addSublayer(roll)
        plate.addSublayer(viewport)

        for text in [title, artist, notice] {
            text.truncationMode = .end
            text.foregroundColor = .white
            text.shadowColor = .black
            text.shadowOffset = .zero
            (text.shadowOpacity, text.shadowRadius) = (Float(GlassPlate.textShadow.opacity), GlassPlate.textShadow.radius)
            plate.addSublayer(text)
        }
        title.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        title.fontSize = 13
        artist.font = NSFont.systemFont(ofSize: 12)
        artist.fontSize = 12
        artist.opacity = 0.6
        artist.alignmentMode = .right
        notice.font = style.font(size: fontSize)
        notice.fontSize = fontSize
        notice.opacity = 0.88
        notice.frame = CGRect(
            x: Self.side, y: viewport.bounds.height * 0.52 - fontSize, width: bounds.width - Self.side * 2, height: ceil(fontSize * 1.5))
        (view as! StageView).onLayout = { [weak self] in self?.rebuildIfNeeded() }
    }

    private func paintGlass(duration: TimeInterval = 0) {
        glass.paint(style.plate(isInSpotlight: isInSpotlight, in: view), cover: accent?.plate, duration: duration)
    }

    func size(fitting available: CGSize) -> CGSize { Self.size }

    func render(_ frame: LyricsFrame) {
        guard frame != self.frame else { return }
        self.frame = frame
        withoutActions { update(animated: true) }
    }

    private func rebuildIfNeeded() {
        let scale = view.window?.backingScaleFactor ?? 2
        guard scale != self.scale else { return }
        self.scale = scale
        withoutActions {
            for text in [title, artist, notice] { text.contentsScale = scale }
            fill(with: nil)
            update(animated: false)
        }
    }

    private func update(animated: Bool) {
        guard scale > 0 else { return }
        var text = ""
        // 间奏时先滚到下一句，唱完后停在最后一句。
        var target: Int?
        let last = (frame.lyrics?.lines.count ?? 0) - 1
        switch frame.content {
        case .hidden: return show(false, animated: animated)
        case .message(let message): text = message
        case .searching: text = LyricsFrame.searchingText
        case .notFound: text = LyricsFrame.notFoundText
        case .title: target = 0
        case .lyrics(let cursor): target = cursor.current ?? cursor.next ?? last
        }
        let lyrics = target == nil ? nil : frame.lyrics
        let isRecolored = frame.accent != accent
        accent = frame.accent
        if isRecolored { paintGlass(duration: animated && !contentFrame.isEmpty ? 0.4 : 0) }
        // 颜色画在字里，要整份重画。
        if isRecolored, self.lyrics != nil, animated { roll.dissolve(duration: 0.4) }
        let isNew = lyrics != self.lyrics || isRecolored
        if isNew { fill(with: lyrics) }
        printHeader()
        notice.string = lyrics == nil ? text : ""

        let animated = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if let target, items.indices.contains(target) {
            if target != current { move(to: target, animated: animated && !isNew && !contentFrame.isEmpty) }
            items[target].line.play(frame.clock, now: CACurrentMediaTime())
        }
        show(true, animated: animated)
    }

    private func show(_ isVisible: Bool, animated: Bool) {
        contentFrame = isVisible ? plate.frame : .zero
        let opacity: Float = isVisible ? 1 : 0
        guard plate.opacity != opacity else { return }
        plate.ease("opacity", to: opacity, duration: 0.25, isAnimated: animated)
        glass.show(isVisible, duration: 0.25, isAnimated: animated)
    }

    /// 歌名占左边，歌手靠右，都放不下时歌名多分一些。
    private func printHeader() {
        title.string = frame.track?.title ?? ""
        artist.string = frame.track?.artist ?? ""
        let width = Self.size.width - Self.side * 2 - 12
        let (left, right) = (title.preferredFrameSize().width, artist.preferredFrameSize().width)
        let artistWidth = min(right, max(width - left, width * 0.4))
        let top = Self.size.height - 13
        title.frame = CGRect(x: Self.side, y: top - 18, width: ceil(min(left, width - artistWidth)) + 1, height: 18)
        artist.frame = CGRect(x: Self.size.width - Self.side - ceil(artistWidth) - 1, y: top - 18.5, width: ceil(artistWidth) + 1, height: 18)
    }

    private func fill(with lyrics: Lyrics?) {
        self.lyrics = lyrics
        (items, current, hovered) = ([], nil, nil)
        roll.sublayers = nil
        roll.removeAnimation(forKey: "position")
        guard let lyrics else { return }
        let style = style.tinted(by: accent)
        let lineStyle = KaraokeLine.Style(
            font: style.font(size: fontSize), color: style.textColor.nsColor, sungColor: style.sungColor.nsColor,
            glowColor: style.glowColor.nsColor, hasGlow: false, shadow: GlassPlate.textShadow, isLeading: true, isJapanese: lyrics.isJapanese, showsFurigana: style.showsFurigana)
        var smallStyle = lineStyle
        smallStyle.font = style.font(size: max(12, fontSize * 0.72))
        smallStyle.showsFurigana = false
        let width = Self.size.width - Self.side * 2
        let padding = (fontSize * 0.42).rounded()
        var top: CGFloat = 0
        for lyric in lyrics.lines {
            let line = KaraokeLine(lyric, style: lineStyle, maxWidth: width, scale: scale)
            var translation: KaraokeLine?
            if style.showsTranslation, let text = lyric.translation, !text.isEmpty {
                translation = KaraokeLine(LyricLine(text: text, start: 0), style: smallStyle, maxWidth: width, scale: scale)
            }
            let height = padding * 2 + line.size.height + (translation.map { $0.size.height + 2 } ?? 0)
            let row = CALayer()
            row.frame = CGRect(x: 0, y: top - height, width: Self.size.width, height: height)
            line.layer.position = CGPoint(x: Self.side, y: height - padding)
            row.addSublayer(line.layer)
            if let translation {
                translation.layer.position = CGPoint(x: Self.side, y: padding + translation.size.height)
                translation.layer.opacity = 0.72
                row.addSublayer(translation.layer)
            }
            roll.addSublayer(row)
            items.append(Item(row: row, line: line, frame: row.frame))
            top -= height
        }
    }

    private func move(to new: Int, animated: Bool) {
        let old = current
        current = new
        if let old {
            // 唱过的颜色淡回白色，不要一下子跳掉。
            if animated { items[old].line.layer.dissolve(duration: 0.3) }
            items[old].line.reset()
            items[old].line.setGlow(false, isAnimated: animated)
        }
        items[new].line.setGlow(true, isAnimated: animated)
        // 当前句的中线在上面 48% 处。
        let position = CGPoint(x: 0, y: (viewport.bounds.height * 0.52 - items[new].frame.midY).rounded())
        let start = (roll.presentation() ?? roll).position.y, travel = start - position.y
        if animated, let old, abs(travel) < viewport.bounds.height {
            roll.removeAnimation(forKey: "position")
            roll.position = position
            // 只动看得见的。往后唱时下面的行依次晚一点，往回跳时反过来。
            let (low, high) = (min(start, position.y), max(start, position.y))
            for (index, item) in items.enumerated() where item.frame.maxY + high > 0 && item.frame.minY + low < viewport.bounds.height {
                item.row.slide(from: travel, order: max(0, new >= old ? index - old : old - index))
            }
        } else {
            // 跳得太远，中间的行来不及看，整块滚过去。
            roll.ease("position", to: position, duration: 0.52, curve: Self.settle, isAnimated: animated)
        }
        for index in items.indices {
            fade(index, animated: animated)
            shrink(index, animated: animated)
        }
    }

    /// 没唱到的句子小一点，左边对齐不动。
    private func shrink(_ index: Int, animated: Bool) {
        let scale = index == current ? 1 : 0.96
        let left = (Self.side - Self.size.width / 2) * (1 - scale)
        let transform = CATransform3DScale(CATransform3DMakeTranslation(left, 0, 0), scale, scale, 1), row = items[index].row
        guard !CATransform3DEqualToTransform(row.sublayerTransform, transform) else { return }
        row.ease("sublayerTransform", to: transform, duration: 0.4, curve: Self.settle, isAnimated: animated)
    }

    private func fade(_ index: Int, animated: Bool) {
        let distance = abs(index - (current ?? 0))
        let opacity: Float = distance == 0 || index == hovered ? 1 : 0.74 - Float(min(4, distance)) * 0.1
        guard items[index].row.opacity != opacity else { return }
        items[index].row.ease("opacity", to: opacity, duration: 0.3, curve: CAMediaTimingFunction(name: .easeOut), isAnimated: animated)
    }

    // MARK: 鼠标

    func line(at point: CGPoint) -> Int? {
        guard let root = view.layer, !contentFrame.isEmpty, viewport.frame.contains(point) else { return nil }
        let y = roll.convert(point, from: root).y
        return items.firstIndex { $0.frame.minY <= y && y < $0.frame.maxY }
    }

    func word(at point: CGPoint) -> LyricsTarget? {
        guard let root = view.layer, let index = line(at: point) else { return nil }
        let line = items[index].line
        return line.word(at: line.layer.convert(point, from: root))
    }

    func hover(at point: CGPoint?) {
        let new = point.flatMap(line)
        guard new != hovered else { return }
        let old = hovered
        hovered = new
        withoutActions {
            if let old, items.indices.contains(old) {
                items[old].row.backgroundColor = nil
                fade(old, animated: true)
            }
            if let new {
                // 对齐时点的是字，不是整句，只让这一句变亮。
                items[new].row.backgroundColor = isAligning ? nil : CGColor(gray: 1, alpha: 0.06)
                fade(new, animated: true)
            }
        }
    }
}
