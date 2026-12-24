import AppKit
import LyricsCore
import LyricsOverlay
import Observation

/// 点字对齐时跟在歌词旁边的工具条：换歌、播放、微调偏移、归零、完成。按 Esc 也算完成。
@MainActor
final class AlignBar {
    /// 窗口比工具条每边大这么多，影子才不会被裁掉。
    static let outset: CGFloat = 44
    /// 与歌词的距离，歌词下面不到 `room` 就放到上面。
    private static let gap: CGFloat = 12, room: CGFloat = 62

    private let controller: LyricsController
    private let finish: () -> Void
    private var panel: KeyPanel?

    init(controller: LyricsController, finish: @escaping () -> Void) {
        (self.controller, self.finish) = (controller, finish)
    }

    /// 都是屏幕坐标。
    func show(beside lyrics: CGRect, in screen: CGRect, isAnimated: Bool) {
        let size = AlignBarView.size
        let isBelow = lyrics.minY - screen.minY >= Self.room
        let x = min(max(lyrics.midX - size.width / 2, screen.minX + Self.gap), screen.maxX - Self.gap - size.width)
        let y = isBelow ? lyrics.minY - Self.gap - size.height : min(lyrics.maxY + Self.gap, screen.maxY - Self.gap - size.height)
        let frame = CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size).insetBy(dx: -Self.outset, dy: -Self.outset)
        guard let panel else { return open(at: frame) }
        guard panel.frame != frame else { return }
        let isAnimated = isAnimated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = isAnimated ? 0.25 : 0
            context.timingFunction = MainPanelDesign.curve
            panel.animator().setFrame(frame, display: true)
        }
        // 零时长的动画用来顶掉还没走完的移动。
        if !isAnimated { panel.setFrame(frame, display: true) }
    }

    private func open(at frame: CGRect) {
        let panel = KeyPanel(contentRect: frame, level: MainPanelDesign.lyricsLevel)
        panel.title = String(localized: "点字对齐")
        panel.contentView = AlignBarView(controller: controller, finish: finish)
        panel.onCancel = finish
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            panel.animator().alphaValue = 1
        }
        self.panel = panel
    }

    func close() {
        guard let panel else { return }
        self.panel = nil
        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        }
    }
}

private final class AlignBarView: NSView {
    /// 四周 4 点黑边，七格各 40 点，读数占两格，格与格之间 1 点。
    static let size = CGSize(width: 376, height: 48)

    private let controller: LyricsController
    private let finish: () -> Void
    private let canvas = PanelLayer(), readout = PanelLayer(), focus = PanelLayer()
    private var art: PanelArt?
    private var play, zero: BarKey!
    private var shown = ""

    init(controller: LyricsController, finish: @escaping () -> Void) {
        (self.controller, self.finish) = (controller, finish)
        let outset = AlignBar.outset
        super.init(frame: CGRect(x: 0, y: 0, width: Self.size.width + outset * 2, height: Self.size.height + outset * 2))
        let host = NSView(frame: bounds)
        host.layer = PanelLayer()
        host.wantsLayer = true
        canvas.isGeometryFlipped = true
        canvas.frame = bounds
        host.layer?.addSublayer(canvas)
        addSubview(host)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "点字对齐"))
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.autorecalculatesKeyViewLoop = true
        rebuildIfNeeded()
        window?.makeFirstResponder(self)
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        rebuildIfNeeded()
    }

    /// 没有选中任何键时，空格是播放，与主界面一样。
    override func keyDown(with event: NSEvent) { if event.keyCode == 49 { play.keyDown(with: event) } else { super.keyDown(with: event) } }
    override func keyUp(with event: NSEvent) { if event.keyCode == 49 { play.keyUp(with: event) } }

    private func rebuildIfNeeded() {
        guard let scale = window?.backingScaleFactor, art?.scale != scale else { return }
        let art = PanelArt(scale: scale)
        self.art = art
        canvas.sublayers = nil
        subviews.dropFirst().forEach { $0.removeFromSuperview() }
        shown = ""
        build(art)
        update()
    }

    private func build(_ art: PanelArt) {
        let shell = PanelLayer()
        shell.show(art.barCase(size: Self.size), at: CGPoint(x: AlignBar.outset, y: AlignBar.outset))
        canvas.addSublayer(shell)
        var x = AlignBar.outset + 4
        let y = AlignBar.outset + 4
        func key(_ tone: PanelArt.BarTone, _ icon: String, _ label: String, _ press: @escaping () -> Void) -> BarKey {
            let key = BarKey(tone, icon, at: CGPoint(x: x, y: y), art: art, label: label, press: press)
            key.layers.forEach(canvas.addSublayer)
            key.onFocus = { [weak self] in self?.focusChanged($0, $1) }
            addSubview(key)
            x += 41
            return key
        }
        let controller = controller
        _ = key(.dark, "previous", String(localized: "上一首")) { controller.send(.previous) }
        play = key(.dark, "play", String(localized: "播放或暂停")) { controller.send(.togglePlayback) }
        _ = key(.dark, "next", String(localized: "下一首")) { controller.send(.next) }
        _ = key(.slower, "minus", String(localized: "歌词晚 0.05 秒")) { controller.offset -= PanelView.offsetStep }
        canvas.addSublayer(readout)
        readout.frame = CGRect(x: x, y: y, width: 81, height: 40)
        x += 82
        _ = key(.faster, "plus", String(localized: "歌词早 0.05 秒")) { controller.offset += PanelView.offsetStep }
        zero = key(.zero, "zero", String(localized: "偏移归零")) { controller.offset = 0 }
        _ = key(.done, "check", String(localized: "完成"), finish)

        focus.isHidden = true
        focus.borderColor = Ink.white().cg
        focus.borderWidth = 2
        focus.cornerRadius = 3
        canvas.addSublayer(focus)
    }

    private func focusChanged(_ control: PanelControl, _ isFocused: Bool) {
        focus.isHidden = !isFocused
        focus.frame = control.frame
    }

    private func update() {
        guard art != nil, window != nil else { return }
        withObservationTracking { refresh() } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
    }

    private func refresh() {
        play.icon = controller.track != nil && !controller.clock.isPaused ? "pause" : "play"
        zero.isEnabled = controller.offset != 0
        let text = PanelView.signed(controller.offset)
        guard text != shown, let art else { return }
        shown = text
        setAccessibilityValue(String(localized: "偏移 \(text) 秒"))
        let size = CGSize(width: 81, height: 40)
        readout.contentsScale = art.scale
        readout.contents = Painter.image(CGRect(origin: .zero, size: size), scale: art.scale) { painter in
            painter.box(CGRect(origin: .zero, size: size), radius: 1.5, fills: [.color(Ink(0x0B0B0C))], shadows: [.inner(0.5, 0.5, 0, 0, .white(0.16))])
            guard let digits = SevenSegment.whiteImage(text, scale: art.scale) else { return }
            let bleed = SevenSegment.bleed
            // 正负号占的地方总是留着，数字才不会左右跳。
            let right = (size.width + SevenSegment.width(of: "+0.00")) / 2
            let width = SevenSegment.width(of: text) + bleed * 2
            painter.drawUpright(digits, in: CGRect(
                x: ((right + bleed - width) * art.scale).rounded() / art.scale, y: (size.height - SevenSegment.height) / 2 - bleed,
                width: CGFloat(digits.width) / art.scale, height: CGFloat(digits.height) / art.scale))
        }
    }
}
