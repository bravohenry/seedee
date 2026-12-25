import AppKit
import LyricsCore

/// 经典模式：外观来自 LyricsX 默认的桌面歌词，字体换成 Geist。
/// 液态玻璃底板，两行等大的字，唱过的字变成封面的颜色；换句时一行一行弹着往上滑。
/// 各处间距按字号的比例取自 LyricsX，代码是重新写的。
///
/// 竖排时版面照样横着排，再把底板顺时针转 90 度：第一句在右、第二句在左，字从上往下唱。
/// 下面的 `width`、`height` 都是转之前的。
@MainActor
final class ClassicStage: LyricsStage {
    let view: NSView = StageView()
    private(set) var contentFrame = CGRect.zero
    var anchor = CGPoint.zero {
        didSet { if anchor != oldValue { withoutActions { layoutPlate(animated: false) } } }
    }

    var isInSpotlight = false {
        didSet {
            guard isInSpotlight != oldValue else { return }
            withoutActions {
                paintGlass(duration: Self.duration)
                update(animated: true)
            }
        }
    }

    var isAligning = false {
        didSet {
            guard isAligning != oldValue else { return }
            withoutActions {
                plate.borderWidth = isAligning && !style.isBare ? 1 : 0
                update(animated: true)
            }
        }
    }

    private enum Key: Hashable { case message(String), line(Int), translation(Int) }

    private static let duration: TimeInterval = 0.25
    /// 换句时底板伸缩和字差不多同时停。
    private static let plateDuration = CALayer.slideDuration * 0.75
    /// 下一句和译文比正在唱的淡一点。没有底板时淡得少些，免得看不清。
    private var nextOpacity: Float { style.isBare ? 0.85 : 0.8 }
    private static let translationOpacity: Float = 0.88

    private let style: OverlayStyle
    private let inset: CGSize
    private let spacing: CGFloat

    /// 和底板一样大，裁剪滚动中的歌词。它的坐标原点在顶边中央，宽高变化时歌词不用跟着挪。
    private let plate = CALayer()
    /// 没有底板时为空。
    private var glass: GlassPlate?
    private var accent: LyricsAccent?
    private var lines: [Key: KaraokeLine] = [:]
    private var lyrics: Lyrics?
    private var isJapanese = false
    private var frame = LyricsFrame()
    private var isShown = false
    private var renderedSize = CGSize.zero
    private var renderedScale: CGFloat = 0

    init(style: OverlayStyle) {
        self.style = style
        inset = CGSize(width: style.fontSize, height: style.fontSize / 3)
        spacing = style.fontSize / 3
        // 24 号字时是 26 点。
        plate.cornerRadius = style.fontSize * 26 / 24
        plate.borderColor = CGColor(gray: 1, alpha: 0.6)
        if style.isVertical { plate.setAffineTransform(CGAffineTransform(rotationAngle: -.pi / 2)) }
        plate.masksToBounds = true
        plate.opacity = 0
        if style.isBare {
            view.layer?.addSublayer(plate)
        } else {
            glass = GlassPlate(in: view, under: plate, cornerRadius: plate.cornerRadius)
            paintGlass()
        }
        (view as! StageView).onLayout = { [weak self] in self?.rebuildIfNeeded() }
    }

    private func paintGlass(duration: TimeInterval = 0) {
        glass?.paint(style.plate(isInSpotlight: isInSpotlight, in: view), cover: accent?.plate, duration: duration)
    }

    func size(fitting available: CGSize) -> CGSize {
        // 两句各最多折成两行，按较高的中文字体留高度。宽度取偶数，居中时不落在半个像素上。
        let length = ((style.isVertical ? available.height : available.width) / 2).rounded(.down) * 2
        let rowHeight = ceil(style.fontSize * (style.showsFurigana ? 2 : 1.5))
        let thickness = style.isSingleLine ? rowHeight * 2 + inset.height * 2 : rowHeight * 4 + spacing + inset.height * 2
        return style.isVertical
            ? CGSize(width: thickness, height: min(length, max(1100, style.fontSize * 30)))
            : CGSize(width: min(length, max(1100, style.fontSize * 30)), height: thickness)
    }

    func render(_ frame: LyricsFrame) {
        guard frame != self.frame else { return }
        self.frame = frame
        withoutActions { update(animated: true) }
    }

    /// 换到缩放比例不同的显示器时，字要按新的分辨率重画。
    private func rebuildIfNeeded() {
        let scale = view.window?.backingScaleFactor ?? 2
        guard view.bounds.size != renderedSize || scale != renderedScale else { return }
        (renderedSize, renderedScale) = (view.bounds.size, scale)
        withoutActions {
            removeLines()
            update(animated: false)
        }
    }

    private func update(animated: Bool) {
        guard renderedSize.width > 0 else { return }
        var wanted: [(key: Key, line: LyricLine, opacity: Float)] = []
        var clock: PlaybackClock?
        func message(_ text: String) { wanted = [(.message(text), LyricLine(text: text, start: 0), 1)] }
        switch frame.content {
        case .hidden, .notFound(isNew: false):
            break
        case .message(let text):
            message(text)
        case .searching, .title:
            message(frame.titleLine)
        case .notFound(isNew: true):
            message(LyricsFrame.notFoundText)
        case .lyrics(let cursor):
            guard let lyrics = frame.lyrics else { break }
            if lyrics != self.lyrics {
                // 下标只在同一份歌词里有意义。
                if self.lyrics != nil { removeLines() }
                self.lyrics = lyrics
                isJapanese = lyrics.isJapanese
            }
            // 对齐时间奏里也先摆出下一句，等它唱到就能点。
            guard let current = cursor.current ?? (isAligning ? cursor.next : nil) else { break }
            if frame.clock.isPaused, style.hidesWhenPaused, !isInSpotlight, !isAligning {
                // 暂停时隐藏。先停住进度，淡出过程中不再往前走。
                lines[.line(current)]?.play(frame.clock, now: CACurrentMediaTime())
                break
            }
            clock = frame.clock
            wanted = [(.line(current), lyrics.lines[current], 1)]
            if style.isSingleLine {
                break
            } else if style.showsTranslation, let translation = lyrics.lines[current].translation, !translation.isEmpty {
                wanted.append((.translation(current), LyricLine(text: translation, start: 0), Self.translationOpacity))
            } else if let next = cursor.next, next != current {
                wanted.append((.line(next), lyrics.lines[next], nextOpacity))
            }
        }

        let animated = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard !wanted.isEmpty else { return hide(animated: animated) }
        if !isShown { removeLines() }
        let isRecolored = frame.accent != accent
        accent = frame.accent
        if isRecolored { paintGlass(duration: animated && isShown ? 0.4 : 0) }
        if isRecolored, isShown {
            // 颜色画在字里，要整句重画。
            if animated { plate.dissolve(duration: 0.4) }
            removeLines()
        }
        let style = style.tinted(by: accent)
        let scrolls = animated && isShown && !isRecolored
        let glow = style.glowColor.nsColor.withAlphaComponent(style.glowColor.alpha * 0.5)
        let lineStyle = KaraokeLine.Style(
            font: style.font(size: style.fontSize), color: style.textColor.nsColor, sungColor: style.sungColor.nsColor,
            // 光晕平分成两份：没唱的字只有一份，免得白字也被染上颜色，和唱过的分不开；唱过的字两份叠满。
            glowColor: glow, hasGlow: !style.isBare, sungGlow: style.isBare ? nil : (glow, 3),
            shadow: style.isBare ? nil : GlassPlate.textShadow,
            isOutlined: style.isBare, isVertical: style.isVertical, isJapanese: isJapanese, showsFurigana: style.showsFurigana)
        let maxWidth = (style.isVertical ? renderedSize.height : renderedSize.width) - inset.width * 2

        let leaving = lines.filter { key, _ in !wanted.contains { $0.key == key } }
        let isNew = wanted.map { lines[$0.key] == nil }
        var y = -inset.height
        let places = wanted.map { item in
            let line = lines[item.key] ?? KaraokeLine(item.line, style: lineStyle, maxWidth: maxWidth, scale: renderedScale)
            lines[item.key] = line
            defer { y -= line.size.height + spacing }
            return y
        }
        // 有一行留下来时，大家都跟着它走；整组都换掉时，新的一组紧跟在旧的下面，字才不会叠在一起。
        let travel = isNew.firstIndex(of: false).map { places[$0] - lines[wanted[$0].key]!.layer.position.y }
            ?? plate.bounds.height - inset.height * 2 + spacing
        for (key, line) in leaving {
            leave(line, travel: travel, animated: scrolls)
            lines[key] = nil
        }
        for (index, item) in wanted.enumerated() {
            let line = lines[item.key]!, layer = line.layer
            if isNew[index] {
                // 新的一句从下面上来，同时淡入。
                layer.position = CGPoint(x: 0, y: places[index] - (scrolls ? travel : 0))
                layer.opacity = scrolls ? 0 : item.opacity
                plate.addSublayer(layer)
            }
            let old = layer.position.y
            layer.position.y = places[index]
            if scrolls { layer.slide(from: old - places[index], order: index) }
            layer.ease("opacity", to: item.opacity, duration: Self.duration, isAnimated: scrolls)
            if index == 0, let clock { line.play(clock, now: CACurrentMediaTime()) } else { line.reset() }
        }

        let wasShown = isShown
        isShown = true
        let width = lines.values.map(\.textWidth).max() ?? 0
        let height = -y - spacing + inset.height
        let bounds = CGRect(
            x: -ceil(width / 2) - inset.width, y: -height,
            width: (ceil(width / 2) + inset.width) * 2, height: height)
        plate.ease("bounds", to: bounds, duration: Self.plateDuration, isAnimated: scrolls)
        layoutPlate(animated: scrolls)
        if !wasShown {
            plate.ease("opacity", to: Float(1), duration: Self.duration, isAnimated: animated)
            glass?.show(true, duration: Self.duration, isAnimated: animated)
        }
    }

    /// 底板以用户选定的位置为中心，太靠边时往里收，保证整句看得见。
    private func layoutPlate(animated: Bool) {
        guard isShown else { return }
        let size = style.isVertical ? CGSize(width: plate.bounds.height, height: plate.bounds.width) : plate.bounds.size
        let half = CGSize(width: size.width / 2, height: size.height / 2)
        let center = CGPoint(
            x: min(max(anchor.x, half.width), max(half.width, view.bounds.width - half.width)),
            y: min(max(anchor.y, half.height), max(half.height, view.bounds.height - half.height)))
        // 四边都落在整数点上，字才不会发虚。
        let position = CGPoint(
            x: (center.x - half.width).rounded() + half.width, y: (center.y - half.height).rounded() + half.height)
        plate.ease("position", to: position, duration: Self.plateDuration, isAnimated: animated)
        if !animated { plate.removeAnimation(forKey: "bounds") }
        contentFrame = plate.frame
        glass?.move(to: contentFrame, duration: Self.plateDuration, isAnimated: animated)
    }

    func word(at point: CGPoint) -> LyricsTarget? {
        guard let root = view.layer else { return nil }
        for (key, line) in lines {
            if case .line = key, let word = line.word(at: line.layer.convert(point, from: root)) { return word }
        }
        return nil
    }

    private func hide(animated: Bool) {
        guard isShown else { return }
        isShown = false
        contentFrame = .zero
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                // 淡出后清掉歌词，隐藏时不留任何还在跑的动画。
                if let self, !self.isShown { self.removeLines() }
            }
        }
        plate.ease("opacity", to: Float(0), duration: Self.duration, isAnimated: animated)
        glass?.show(false, duration: Self.duration, isAnimated: animated)
        CATransaction.commit()
    }

    private func leave(_ line: KaraokeLine, travel: CGFloat, animated: Bool) {
        let layer = line.layer
        guard animated else { return layer.removeFromSuperlayer() }
        layer.position.y += travel
        layer.slide(from: -travel, order: 0)
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { layer.removeFromSuperlayer() } }
        layer.ease("opacity", to: Float(0), duration: Self.duration)
        CATransaction.commit()
    }

    private func removeLines() {
        lines = [:]
        plate.sublayers?.forEach { $0.removeFromSuperlayer() }
    }
}
