import AppKit
import LyricsCore

/// 跑马灯模式：一块大小不变的黑玻璃，不透出背景。长句跟着唱到的位置横移。
@MainActor
final class TickerStage: LyricsStage {
    private static let width: CGFloat = 620
    private static let padding = CGSize(width: 20, height: 14)
    /// 两端渐隐的宽度。
    private static let fade: CGFloat = 40
    /// 歌词上下多露出这么多，光晕才不会被齐边裁断。
    private static let spill: CGFloat = 8
    let margin: CGFloat = 44

    /// 顶上一排彩标，不成立时隐约可见。
    private enum Sign: CaseIterable {
        case playing, paused, wordSynced, translated, shifted, missing

        var ink: Ink {
            switch self {
            case .playing: Ink(0xF4F2EF)
            case .paused, .missing: Ink(0xF5412A)
            case .wordSynced: Ink(0x4AA3D8)
            case .translated: Ink(0xD8336F)
            case .shifted: Ink(0xF2B33A)
            }
        }

        /// 都画在 22 × 18 的框里。
        func draw(on painter: Painter) {
            let box = CGRect(x: 0, y: 0, width: 22, height: 18)
            func fill(_ path: CGPath, _ alpha: CGFloat = 1) { painter.fill(path, .color(ink.faded(alpha)), box) }
            switch self {
            case .playing: fill(svgPath("M7 2v14l11-7z"))
            case .paused: fill(Painter.circle(CGPoint(x: 11, y: 9), 7))
            case .wordSynced:
                fill(svgPath("M1 3h4v5H1zM6.5 3h4v5h-4zM12 3h4v5h-4zM1 10h4v5H1zM6.5 10h4v5h-4z"))
                fill(svgPath("M12 10h4v5h-4zM17.5 3h4v5h-4zM17.5 10h4v5h-4z"), 0.35)
            case .translated:
                fill(svgPath("M1 2h12v9H6l-3 3v-3H1z"))
                fill(svgPath("M15 6h6v8h-1.5v3l-3-3H9v-2h6z"), 0.55)
            case .shifted:
                let clock = CGMutablePath()
                clock.addPath(Painter.circle(CGPoint(x: 11, y: 9), 7.5))
                clock.addPath(svgPath("M10 4h2v4.5l3.5 2-1 1.7L10 9.6z"))
                fill(clock)
            case .missing: fill(svgPath("M11 1 21 17H1zM10 6.5v5h2v-5zM10 13v2h2v-2z"))
            }
        }
    }

    let view: NSView = StageView()
    private(set) var contentFrame = CGRect.zero
    var anchor = CGPoint.zero { didSet { if anchor != oldValue { withoutActions(place) } } }
    var isInSpotlight = false { didSet { if isInSpotlight != oldValue { withoutActions { update(animated: true) } } } }
    var isAligning = false { didSet { if isAligning != oldValue { withoutActions { update(animated: true) } } } }

    private var style: OverlayStyle
    /// 没有换上封面颜色的样式。
    private let plain: OverlayStyle
    private var accent: LyricsAccent?
    private let runHeight: CGFloat
    private let glassSize: CGSize
    private let glass = CALayer(), time = CALayer(), run = CALayer()
    private let leftEdge = CALayer(), rightEdge = CALayer()
    private let subtitle = CATextLayer()
    private var signs: [Sign: CALayer] = [:]

    private enum Row: Equatable { case text(String), line(Int), dots(Int) }
    private var row: Row?
    private var line: KaraokeLine?
    private var dots: [CALayer] = []
    private var rowLayer: CALayer?

    private var frame = LyricsFrame()
    private var lyrics: Lyrics?
    private var (isWordSynced, isTranslated, isJapanese) = (false, false, false)
    private var isShown = false
    private var scale: CGFloat = 0
    private var shownTime = ""
    private var timer: Timer?

    init(style: OverlayStyle) {
        (self.style, plain) = (style, style)
        runHeight = ceil(style.fontSize * (style.showsFurigana ? 2 : 1.4))
        // 从上到下：彩标 20，空 8，歌词，空 6，小字 18。
        glassSize = CGSize(width: Self.width, height: Self.padding.height * 2 + 20 + 8 + runHeight + 6 + 18)
        let top = glassSize.height - Self.padding.height
        glass.bounds = CGRect(origin: .zero, size: glassSize)
        glass.opacity = 0
        view.layer?.addSublayer(glass)

        for (index, sign) in Sign.allCases.enumerated() {
            let layer = CALayer()
            layer.frame = CGRect(x: Self.padding.width + CGFloat(index) * 36, y: top - 19, width: 22, height: 18)
            layer.opacity = 0.1
            signs[sign] = layer
            glass.addSublayer(layer)
        }
        glass.addSublayer(time)

        run.frame = CGRect(
            x: Self.padding.width, y: top - 28 - runHeight, width: Self.width - Self.padding.width * 2, height: runHeight
        ).insetBy(dx: 0, dy: -Self.spill)
        run.masksToBounds = true
        run.mask = makeFades()
        glass.addSublayer(run)

        subtitle.frame = CGRect(x: Self.padding.width, y: Self.padding.height, width: run.frame.width, height: 18)
        subtitle.font = style.font(size: 13)
        subtitle.fontSize = 13
        subtitle.foregroundColor = Ink(0xA9A6A3).cg
        subtitle.truncationMode = .end
        glass.addSublayer(subtitle)
        (view as! StageView).onLayout = { [weak self] in self?.rebuildIfNeeded() }
    }

    /// 两端各一道渐隐，上面盖一块实的。横移到头时那块是满的，等于没有渐隐。
    private func makeFades() -> CALayer {
        let mask = CALayer()
        mask.frame = run.bounds
        let middle = CALayer()
        middle.frame = mask.bounds.insetBy(dx: Self.fade, dy: 0)
        middle.backgroundColor = .black
        mask.addSublayer(middle)
        for (edge, x, colors) in [
            (leftEdge, 0, [CGColor.clear, CGColor.black]), (rightEdge, mask.bounds.width - Self.fade, [CGColor.black, CGColor.clear]),
        ] {
            let gradient = CAGradientLayer()
            gradient.frame = CGRect(x: x, y: 0, width: Self.fade, height: mask.bounds.height)
            (gradient.startPoint, gradient.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
            gradient.colors = colors
            edge.frame = gradient.frame
            edge.backgroundColor = .black
            mask.addSublayer(gradient)
            mask.addSublayer(edge)
        }
        return mask
    }

    func size(fitting available: CGSize) -> CGSize {
        CGSize(width: glassSize.width + margin * 2, height: glassSize.height + margin * 2)
    }

    func render(_ frame: LyricsFrame) {
        guard frame != self.frame else { return }
        self.frame = frame
        withoutActions { update(animated: true) }
    }

    private func rebuildIfNeeded() {
        let scale = view.window?.backingScaleFactor ?? 2
        withoutActions {
            place()
            guard scale != self.scale else { return }
            self.scale = scale
            drawGlass()
            for (sign, layer) in signs {
                layer.contentsScale = scale
                layer.contents = Painter.image(CGRect(x: 0, y: 0, width: 22, height: 18), scale: scale, sign.draw)
            }
            subtitle.contentsScale = scale
            (row, shownTime) = (nil, "")
            update(animated: false)
        }
    }

    private func drawGlass() {
        let picture = CALayer()
        picture.name = "glass"
        picture.frame = glass.bounds.insetBy(dx: -margin, dy: -margin)
        picture.contentsScale = scale
        let rect = CGRect(origin: .zero, size: glassSize)
        picture.contents = Painter.image(rect.insetBy(dx: -margin, dy: -margin), scale: scale) { painter in
            painter.box(
                rect, radius: 3,
                fills: [.linear(115, [(0, Ink(0x252423)), (0.34, Ink(0x252423)), (0.342, Ink(0x171615)), (1, Ink(0x100F0E))])],
                shadows: [
                    .inner(0, 0, 0, 0.5, .white(0.14)), .outer(0, 0, 0, 0.5, .black()),
                    .outer(4, 8, 12, -2, .black(0.28)), .outer(12, 24, 36, -8, .black(0.34)),
                ])
        }
        glass.sublayers?.first { $0.name == "glass" }?.removeFromSuperlayer()
        glass.insertSublayer(picture, at: 0)
    }

    /// 玻璃以用户选定的位置为中心，不出 `view`。
    private func place() {
        let half = CGSize(width: glassSize.width / 2, height: glassSize.height / 2)
        guard view.bounds.width > 0 else { return }
        let center = CGPoint(
            x: min(max(anchor.x, half.width), max(half.width, view.bounds.width - half.width)),
            y: min(max(anchor.y, half.height), max(half.height, view.bounds.height - half.height)))
        glass.position = CGPoint(x: (center.x - half.width).rounded() + half.width, y: (center.y - half.height).rounded() + half.height)
        if isShown { contentFrame = glass.frame }
    }

    // MARK: 内容

    private func update(animated: Bool) {
        guard scale > 0 else { return }
        if frame.lyrics != lyrics {
            lyrics = frame.lyrics
            isWordSynced = lyrics?.isWordSynced ?? false
            isTranslated = lyrics?.lines.contains { $0.translation?.isEmpty == false } ?? false
            isJapanese = lyrics?.isJapanese ?? false
            row = nil
        }
        if frame.accent != accent {
            accent = frame.accent
            style = plain.tinted(by: accent)
            row = nil
        }
        let animated = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let isPausedAway = frame.clock.isPaused && style.hidesWhenPaused && !isInSpotlight && !isAligning
        guard let (row, small) = content, !isPausedAway || isMessage else {
            // 先停住进度，淡出过程中不再往前走。
            if frame.clock.isPaused { follow() }
            return show(false, animated: animated)
        }
        if row != self.row { replaceRow(with: row, animated: animated && isShown) }
        if subtitle.string as? String != small { subtitle.string = small }
        follow()
        for (sign, layer) in signs {
            let opacity: Float = isLit(sign) ? 1 : 0.1
            if layer.opacity != opacity { layer.ease("opacity", to: opacity, duration: 0.09, isAnimated: animated) }
        }
        show(true, animated: animated)
        tick()
    }

    private var isMessage: Bool { if case .message = frame.content { true } else { false } }

    /// 中间一行和底下的小字。
    private var content: (Row, String)? {
        let title = (Row.text(frame.track?.title ?? ""), frame.track?.artist ?? "")
        switch frame.content {
        case .hidden, .notFound(isNew: false): return nil
        case .message(let text): return (.text(text), "")
        case .title: return title
        case .searching: return (title.0, LyricsFrame.searchingText)
        case .notFound(isNew: true): return (title.0, LyricsFrame.notFoundText)
        case .lyrics(let cursor):
            guard let lyrics else { return nil }
            let next = cursor.next.map { lyrics.lines[$0].text } ?? ""
            if let current = cursor.current {
                let translation = style.showsTranslation ? lyrics.lines[current].translation ?? "" : ""
                return (.line(current), translation.isEmpty ? next : translation)
            }
            // 间奏里三个点依次亮起。对齐时换成下一句，等它唱到就能点。
            if let index = cursor.next { return isAligning ? (.line(index), "") : (.dots(index), next) }
            return title
        }
    }

    private func isLit(_ sign: Sign) -> Bool {
        switch sign {
        case .playing: frame.track != nil && !frame.clock.isPaused
        case .paused: frame.track != nil && frame.clock.isPaused
        case .wordSynced: isWordSynced
        case .translated: isTranslated
        case .shifted: frame.isShifted
        case .missing: if case .notFound = frame.content { true } else { false }
        }
    }

    private func replaceRow(with new: Row, animated: Bool) {
        if let old = rowLayer {
            CATransaction.begin()
            CATransaction.setCompletionBlock { MainActor.assumeIsolated { old.removeFromSuperlayer() } }
            old.ease("opacity", to: Float(0), duration: 0.16, isAnimated: animated)
            CATransaction.commit()
        }
        row = new
        (line, dots) = (nil, [])
        let layer = CALayer()
        layer.frame = run.bounds
        switch new {
        case .text(let text): line = add(LyricLine(text: text, start: 0), to: layer)
        case .line(let index): line = add(lyrics!.lines[index], to: layer)
        case .dots:
            let (side, gap) = (style.fontSize * 0.2, style.fontSize * 0.42)
            for index in 0..<3 {
                let dot = CALayer(), light = CALayer()
                dot.frame = CGRect(x: CGFloat(index) * (side + gap), y: (run.bounds.height - side) / 2, width: side, height: side)
                dot.backgroundColor = CGColor(gray: 1, alpha: 0.34)
                light.frame = dot.bounds
                light.backgroundColor = style.sungColor.nsColor.cgColor
                light.shadowColor = style.sungColor.nsColor.cgColor
                (light.shadowOffset, light.shadowOpacity, light.shadowRadius) = (.zero, 1, style.fontSize * 0.15)
                light.opacity = 0
                for circle in [dot, light] { circle.cornerRadius = side / 2 }
                dot.addSublayer(light)
                layer.addSublayer(dot)
                dots.append(light)
            }
        }
        rowLayer = layer
        run.addSublayer(layer)
        if animated {
            layer.opacity = 0
            layer.ease("opacity", to: Float(1), duration: 0.16)
        }
    }

    private func add(_ lyric: LyricLine, to layer: CALayer) -> KaraokeLine {
        let text = style.textColor.nsColor
        let line = KaraokeLine(
            lyric, style: KaraokeLine.Style(
                // 没有逐字时间的句子不会变亮，所以不压暗。
                font: style.font(size: style.fontSize), color: lyric.words.isEmpty ? text : text.withAlphaComponent(0.46),
                sungColor: style.sungColor.nsColor, glowColor: style.glowColor.nsColor, hasGlow: false,
                sungGlow: (style.glowColor.nsColor.withAlphaComponent(style.glowColor.alpha * 0.6), min(6, style.fontSize * 0.2)), isLeading: true, isJapanese: isJapanese, showsFurigana: style.showsFurigana),
            maxWidth: .infinity, scale: scale)
        line.layer.position = CGPoint(x: 0, y: ((run.bounds.height + line.size.height) / 2).rounded())
        layer.addSublayer(line.layer)
        return line
    }

    // MARK: 跟着歌曲走

    private func follow() {
        let (clock, now) = (frame.clock, CACurrentMediaTime())
        if case .dots(let next) = row, let lyrics {
            let from = next > 0 ? (lyrics.lines[next - 1].end ?? lyrics.lines[next - 1].start) + Lyrics.holdAfterEnd : 0
            let step = (lyrics.lines[next].start - from) / 3
            for (index, dot) in dots.enumerated() {
                let start = from + step * Double(index)
                dot.follow(clock, "opacity", [(start, 0), (start + step, 1)], now: now)
            }
        }
        line?.play(clock, now: now)
        let limit = max(0, (line?.textWidth ?? 0) - run.bounds.width)
        var route: [(time: TimeInterval, x: CGFloat)] = []
        if limit > 0, case .line(let index) = row, let lyrics, let line {
            var path = line.path
            if path.isEmpty {
                let lyric = lyrics.lines[index]
                let end = lyric.end ?? (index + 1 < lyrics.lines.count ? lyrics.lines[index + 1].start : lyric.start + 5)
                path = [(lyric.start, 0), (end, line.textWidth)]
            }
            route = Self.route(along: path, viewport: run.bounds.width, limit: limit)
        }
        guard !route.isEmpty else {
            for (layer, key) in [(line?.layer, "position.x"), (leftEdge, "opacity"), (rightEdge, "opacity")] { layer?.removeAnimation(forKey: key) }
            line?.layer.position.x = 0
            leftEdge.opacity = 1
            rightEdge.opacity = limit > 0 ? 0 : 1
            return
        }
        line?.layer.follow(clock, "position.x", route.map { ($0.time, -$0.x) }, now: now)
        leftEdge.follow(clock, "opacity", route.map { ($0.time, 1 - min(1, $0.x / Self.fade)) }, now: now)
        rightEdge.follow(clock, "opacity", route.map { ($0.time, 1 - min(1, (limit - $0.x) / Self.fade)) }, now: now)
    }

    /// 横移的路线：唱到的位置停在正中，两头不留空。每秒取 30 个点，抹平字与字之间的停顿。
    static func route(along path: [(time: TimeInterval, x: CGFloat)], viewport: CGFloat, limit: CGFloat) -> [(time: TimeInterval, x: CGFloat)] {
        guard let first = path.first, let last = path.last, last.time > first.time else { return [] }
        var (segment, x) = (0, CGFloat.zero)
        // 唱完后再给半秒，让它停稳。
        return stride(from: first.time, through: last.time + 0.5, by: 1.0 / 30).map { time in
            while segment + 2 < path.count, path[segment + 1].time <= time { segment += 1 }
            let (from, to) = (path[segment], path[segment + 1])
            let share = to.time > from.time ? min(1, (time - from.time) / (to.time - from.time)) : 1
            let target = min(max(from.x + (to.x - from.x) * share - viewport / 2, 0), limit)
            x += (target - x) * 0.23
            return (time, x)
        }
    }

    /// 右上角的时间一秒变一次，看不见或暂停时不醒来。
    private func tick() {
        timer?.invalidate()
        timer = nil
        guard isShown else { return }
        let (clock, now) = (frame.clock.shifted(by: -frame.lead), CACurrentMediaTime())
        // 定时器可能早到一点点。
        let position = max(0, clock.position(at: now)) + 0.005
        let text = frame.track == nil ? "" : String(format: "%02d:%02d", Int(position) / 60, Int(position) % 60)
        if text != shownTime {
            shownTime = text
            let bleed = SevenSegment.bleed
            let width = SevenSegment.width(of: text)
            withoutActions {
                time.contentsScale = scale
                time.contents = text.isEmpty ? nil : SevenSegment.whiteImage(text, scale: scale)
                time.frame = CGRect(
                    x: glassSize.width - Self.padding.width - width, y: glassSize.height - Self.padding.height - 19, width: width, height: SevenSegment.height
                ).insetBy(dx: -bleed, dy: -bleed)
            }
        }
        guard let next = clock.hostTime(at: position.rounded(.down) + 1) else { return }
        let timer = Timer(timeInterval: max(0.001, next - now), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func show(_ isVisible: Bool, animated: Bool) {
        guard isVisible != isShown else { return }
        isShown = isVisible
        contentFrame = isVisible ? glass.frame : .zero
        glass.ease("opacity", to: Float(isVisible ? 1 : 0), duration: 0.25, isAnimated: animated)
        if !isVisible { tick() }
    }

    func word(at point: CGPoint) -> LyricsTarget? {
        guard let root = view.layer, let line, case .line = row, run.bounds.contains(run.convert(point, from: root)) else { return nil }
        // 句子可能正在横移，按眼前的位置算。
        let shift = (line.layer.presentation() ?? line.layer).position.x - line.layer.position.x
        return line.word(at: line.layer.convert(CGPoint(x: point.x - shift, y: point.y), from: root))
    }
}
