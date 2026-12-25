import AppKit

/// 主界面打开和关闭的全部数值，来自设计线程。
@MainActor
enum MainPanelDesign {
    static let shadeOpacity = 0.5
    static let opening = (duration: 0.24, scale: 0.96)
    static let closing = (duration: 0.18, scale: 0.98)
    static let curve = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
    /// 桌面歌词让开时与面板的距离，屏幕矮时可以缩小到下面的最小值。
    static let lyricsGap: CGFloat = 32
    static let minimumLyricsGap: CGFloat = 16
    /// 桌面歌词与屏幕边缘的距离。
    static let screenEdge: CGFloat = 8

    /// 面板没有放大时的圆角。
    static let cornerRadius: CGFloat = 4
    /// 浅色外观下的两层外影。遮罩已经把面板和背景分开，只要很弱的一点。模糊值是 CSS 的写法。
    static let shadows: [(down: CGFloat, blur: CGFloat, opacity: Float)] = [(1, 3, 0.22), (10, 36, 0.14)]
    /// 外面一圈细边：浅色外观下是黑的；深色外观下看不见影子，用白边定轮廓。
    static let rim = (width: 0.5, darkOpacity: 0.38, lightOpacity: 0.2)
    /// 窗口比面板每边大这么多，外影才不会被裁掉。
    static let outset: CGFloat = 48

    // 从下到上：菜单栏图标、遮罩、桌面歌词、面板。都低于弹出菜单，面板里的菜单才能显示在上面。
    static let shadeLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    static let lyricsLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
    static let panelLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
}

/// 主界面的窗口：在鼠标所在的屏幕正中打开，所有显示器的其余地方压暗，点外面或按 Esc 关闭。
/// 只管窗口，不知道里面放什么。
@MainActor
final class MainPanel: NSObject, NSWindowDelegate {
    typealias Design = MainPanelDesign

    /// 即将在这个位置打开。返回要往上挪多少，给桌面歌词腾地方。
    var onOpen: ((_ panel: CGRect, _ screen: CGRect) -> CGFloat)?
    /// 开始关闭。
    var onClose: (() -> Void)?
    /// 遮罩已经完全消失。
    var onClosed: (() -> Void)?

    /// 参数是要打开的屏幕。
    private let content: (CGRect) -> NSView
    private(set) var isOpen = false
    /// 每次开或关加一。快速连点时，前一次淡出的收尾不能把后来的窗口收掉。
    private var generation = 0
    /// 淡出结束才清空，中途重新打开时接着用。
    private var panel: NSPanel?
    private var shades: [NSPanel] = []
    private var screen = CGRect.zero
    private var screenObserver: (any NSObjectProtocol)?

    init(content: @escaping (CGRect) -> NSView) {
        self.content = content
        super.init()
        // 插拔显示器后遮罩对不上屏幕，直接关掉。
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
    }

    func open() {
        // 有警告框或文件选择框时，别的窗口点不动，遮罩会关不掉。
        guard !isOpen, NSApp.modalWindow == nil else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        // 正在淡出的可以接着用，除非鼠标已经到了另一块屏幕，或者显示器变了。
        if self.screen != screen.frame || shades.map(\.frame) != NSScreen.screens.map(\.frame) { discard() }
        if panel == nil {
            let panel = makePanel(centeredIn: screen.frame)
            // 每个显示器有自己的桌面空间，一个窗口盖不住两块屏幕。
            shades = NSScreen.screens.map { makeShade(covering: $0.frame) }
            for window in shades + [panel] { window.alphaValue = 0 }
            self.panel = panel
            self.screen = screen.frame
        }
        guard let panel else { return }
        isOpen = true
        generation += 1
        let lift = onOpen?(panel.frame.insetBy(dx: Design.outset, dy: Design.outset), screen.frame) ?? 0
        if lift > 0 { panel.setFrameOrigin(CGPoint(x: panel.frame.minX, y: panel.frame.minY + lift)) }
        for window in shades + [panel] {
            window.ignoresMouseEvents = false
            window.orderFrontRegardless()
        }
        panel.makeKey()
        panel.delegate = self
        animate(to: 1, scale: 1, from: Design.opening.scale, duration: Design.opening.duration)
    }

    func close() {
        guard isOpen, let panel else { return }
        isOpen = false
        generation += 1
        let current = generation
        panel.delegate = nil
        // 淡出期间就不再挡鼠标。
        (shades + [panel]).forEach { $0.ignoresMouseEvents = true }
        onClose?()
        animate(to: 0, scale: Design.closing.scale, from: 1, duration: Design.closing.duration) { [weak self] in
            guard let self, generation == current else { return }
            discard()
            onClosed?()
        }
    }

    private func discard() {
        (shades + [panel].compactMap(\.self)).forEach { $0.orderOut(nil) }
        panel = nil
        shades = []
    }

    /// 切到别的应用，或从面板里打开了设置等窗口。
    func windowDidResignKey(_ notification: Notification) { close() }

    // MARK: 窗口

    func makePanel(centeredIn screen: CGRect) -> NSPanel {
        let view = content(screen)
        let size = view.fittingSize
        let origin = CGPoint(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded())
        let frame = CGRect(origin: origin, size: size).insetBy(dx: -Design.outset, dy: -Design.outset)
        let panel = KeyPanel(contentRect: frame, level: Design.panelLevel)
        // 缩放加在外面这一层，外影跟着一起缩放。窗口大小不跟着内容变，面板才不会离开正中。
        let container = DismissView(frame: CGRect(origin: .zero, size: frame.size))
        container.wantsLayer = true
        view.frame = container.bounds.insetBy(dx: Design.outset, dy: Design.outset)
        container.inside = view.frame
        container.onClick = { [weak self] in self?.close() }
        // 内容整体放大了多少，圆角就跟着放大多少。
        let radius = Design.cornerRadius * view.frame.width / view.bounds.width
        container.addSubview(OutlineView(frame: container.bounds, around: view.frame, radius: radius))
        container.addSubview(view)
        panel.contentView = container
        panel.onCancel = { [weak self] in self?.close() }
        return panel
    }

    func makeShade(covering screen: CGRect) -> NSPanel {
        let shade = FloatingPanel(contentRect: screen, level: Design.shadeLevel)
        let view = DismissView()
        view.onClick = { [weak self] in self?.close() }
        shade.contentView = view
        shade.backgroundColor = .black.withAlphaComponent(Design.shadeOpacity)
        return shade
    }

    /// 都从此刻的样子出发，所以开到一半关上、关到一半打开都不会跳。`from` 只在没有动画在跑时用。
    private func animate(
        to alpha: CGFloat, scale: CGFloat, from initial: CGFloat, duration: TimeInterval, then finish: (@MainActor () -> Void)? = nil
    ) {
        if let layer = panel?.contentView?.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let animation = CABasicAnimation(keyPath: "transform")
            let current = layer.animation(forKey: "scale") == nil ? nil : layer.presentation()?.transform
            animation.fromValue = current ?? Self.scaling(initial, in: layer.bounds)
            animation.toValue = Self.scaling(scale, in: layer.bounds)
            animation.duration = duration
            animation.timingFunction = Design.curve
            // 视图的图层由 AppKit 管理，不改它本身的 transform。缩小后要停住，直到窗口消失。
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = scale == 1
            layer.add(animation, forKey: "scale")
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = Design.curve
            for window in shades + [panel].compactMap(\.self) { window.animator().alphaValue = alpha }
        } completionHandler: {
            MainActor.assumeIsolated { finish?() }
        }
    }

    /// 视图图层的原点在左下角，所以先移到中心再缩放。
    private static func scaling(_ scale: CGFloat, in bounds: CGRect) -> CATransform3D {
        let transform = CATransform3DMakeTranslation(bounds.midX * (1 - scale), bounds.midY * (1 - scale), 0)
        return CATransform3DScale(transform, scale, scale, 1)
    }
}

/// 不激活本应用，所以关掉后焦点自然回到原来的应用；全屏应用上也能直接出现，不会切换桌面。
class FloatingPanel: NSPanel {
    init(contentRect: CGRect, level: NSWindow.Level) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        animationBehavior = .none
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    /// 系统会把窗口往下推，让出菜单栏。遮罩要盖住整个屏幕。
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
}

final class KeyPanel: FloatingPanel {
    var onCancel: (() -> Void)?
    /// 无边框窗口默认收不到键盘。
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// 点这里就关闭主界面：遮罩，以及面板四周画外影的地方。
private final class DismissView: NSView {
    var onClick: (() -> Void)?
    /// 面板本身。它没有处理的点击会传到这里，不能算点外面。
    var inside = CGRect.null

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// 双击菜单栏图标时，第二下会落在刚出现的遮罩上，不能算关闭。
    override func mouseDown(with event: NSEvent) { if event.clickCount == 1 { click(event) } }
    override func rightMouseDown(with event: NSEvent) { click(event) }
    override func otherMouseDown(with event: NSEvent) { click(event) }

    private func click(_ event: NSEvent) {
        if !inside.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
}

/// 面板的轮廓：一圈细边，浅色外观下再加外影。只画在面板外面。
private final class OutlineView: NSView {
    private let panel: CGRect
    private let radius: CGFloat

    init(frame: CGRect, around panel: CGRect, radius: CGFloat) {
        (self.panel, self.radius) = (panel, radius)
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        redraw()
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { redraw() }
    override func viewDidChangeBackingProperties() { redraw() }
    override func viewDidChangeEffectiveAppearance() { redraw() }

    private func redraw() {
        let scale = window?.backingScaleFactor ?? 2
        let shape = Self.path(panel, radius: radius)
        let outside = CAShapeLayer()
        outside.contentsScale = scale
        outside.path = Self.ring(from: shape, to: CGPath(rect: bounds, transform: nil))
        outside.fillRule = .evenOdd
        layer?.mask = outside

        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let (width, darkOpacity, lightOpacity) = MainPanelDesign.rim
        let rim = CAShapeLayer()
        rim.contentsScale = scale
        rim.path = Self.ring(
            from: shape, to: Self.path(panel.insetBy(dx: -width, dy: -width), radius: radius + width))
        rim.fillRule = .evenOdd
        rim.fillColor = isDark ? CGColor(gray: 1, alpha: lightOpacity) : CGColor(gray: 0, alpha: darkOpacity)
        var layers: [CALayer] = []
        if !isDark {
            layers = MainPanelDesign.shadows.map { shadow in
                let layer = CALayer()
                layer.frame = bounds
                layer.shadowPath = shape
                layer.shadowColor = .black
                layer.shadowOpacity = shadow.opacity
                layer.shadowOffset = CGSize(width: 0, height: -shadow.down)
                // CSS 的模糊值是 shadowRadius 的两倍。
                layer.shadowRadius = shadow.blur / 2
                return layer
            }
        }
        layer?.sublayers = layers + [rim]
    }

    private static func path(_ rect: CGRect, radius: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private static func ring(from inner: CGPath, to outer: CGPath) -> CGPath {
        let path = CGMutablePath()
        path.addPath(outer)
        path.addPath(inner)
        return path
    }
}
