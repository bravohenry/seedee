import AppKit
import LyricsCore

/// 悬浮在所有桌面和全屏应用之上的歌词窗口。平时鼠标可以穿透，经过时歌词让开；
/// "移动"和点字对齐时可以拖，列表模式随时能点、能拖。
@MainActor
public final class OverlayWindow {
    private let panel: NSPanel
    private let container = PointerView()
    private let underline = CALayer()
    private let defaults: UserDefaults
    private var stage: any LyricsStage
    private var frame = LyricsFrame()
    private var screenObserver: (any NSObjectProtocol)?
    private var hoverMonitor: Any?
    private var isHovered = false
    /// 用户选定的位置对应的窗口位置。给主界面让路时窗口暂时不在这里。
    private var home = CGRect.zero
    private var target = CGRect.zero
    /// 主界面打开着，歌词浮在遮罩上面。
    private var isInSpotlight = false
    private var obstacle: Obstacle?
    private var isAvoiding = false

    /// 歌词中心的位置，按显示器记录，用相对坐标，换分辨率也不会跑出屏幕。
    private struct Placement: Codable { var display: String; var x: Double; var y: Double }

    /// 列表里点了第几句。
    public var onPickLine: ((Int) -> Void)?
    /// 对齐时点了一个字：它从什么时候唱，按下的时刻（单调时钟）。
    public var onPickWord: ((_ start: TimeInterval, _ hostTime: TimeInterval) -> Void)?
    /// 对齐时歌词占的地方和所在的屏幕，工具条跟着它走。拖动时没有动画。
    public var onAlignmentLayout: ((_ lyrics: CGRect, _ screen: CGRect, _ isAnimated: Bool) -> Void)?

    public init(style: OverlayStyle, defaults: UserDefaults = .standard) {
        self.style = style
        self.defaults = defaults
        stage = style.makeStage()
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Seedee"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        // 比 Dock 高，这样歌词可以放在 Dock 旁边。
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = container
        container.onDrag = { [weak self] in self?.drag(to: $0, mouse: $1) }
        container.onHover = { [weak self] in self?.hover(at: $0) }
        container.onClick = { [weak self] in self?.click(at: $0, hostTime: $1) }
        underline.backgroundColor = .white
        underline.cornerRadius = 0.75
        underline.opacity = 0.9

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.restorePlacement() } }
        installStage()
    }

    public var style: OverlayStyle {
        didSet {
            guard style != oldValue else { return }
            stage.view.removeFromSuperview()
            stage = style.makeStage()
            // 换到另一个位置后，重新判断要不要给主界面让路。
            if placementKey(for: style) != placementKey(for: oldValue) { isAvoiding = false }
            installStage()
        }
    }

    public var isVisible = false {
        didSet {
            guard isVisible != oldValue else { return }
            // 先画好再露面，给主界面让路时才能一步到位。
            renderStage()
            if isVisible { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
            updateHover()
        }
    }

    public var isMovable = false { didSet { if isMovable != oldValue { renderStage() } } }

    /// 点字对齐。歌词可以点、可以拖，暂停和间奏也不收起。
    public var isAligning = false {
        didSet {
            guard isAligning != oldValue else { return }
            if isAligning { isMovable = false }
            stage.isAligning = isAligning
            hover(at: nil)
            renderStage()
            reportAlignment(isAnimated: false)
        }
    }

    public func render(_ frame: LyricsFrame) {
        self.frame = frame
        renderStage()
    }

    private func installStage() {
        panel.sharingType = style.isHiddenFromCapture ? .none : .readOnly
        stage.isInSpotlight = isInSpotlight
        stage.isAligning = isAligning
        container.addSubview(stage.view)
        // 先有内容再定位置，让路时才能一步到位。
        renderStage()
        restorePlacement()
    }

    private func renderStage() {
        // 看不见时什么都不画，歌词换句也不做事。
        var frame = isVisible ? frame : LyricsFrame()
        // 移动时用固定文字，暂停或间奏中也有东西可拖。列表本来就一直在。
        if isMovable, style.mode != .list || frame.content == .hidden { frame.content = .message(String(localized: "拖动到想要的位置")) }
        let old = stage.contentFrame
        stage.render(frame)
        moveIfBlocked(animated: true)
        updateHover()
        if stage.contentFrame != old { reportAlignment(isAnimated: true) }
        if let point = container.mouse { hover(at: point) }
    }

    // MARK: 主界面打开时

    /// 主界面占的地方，屏幕坐标。
    public struct Obstacle {
        public var panel, screen: CGRect
        /// 歌词与面板的距离。地方不够时可以缩小到 `minimumGap`。
        public var gap, minimumGap: CGFloat
        /// 歌词与屏幕边缘的距离。
        public var edge: CGFloat

        public init(panel: CGRect, screen: CGRect, gap: CGFloat, minimumGap: CGFloat, edge: CGFloat) {
            (self.panel, self.screen, self.gap, self.minimumGap, self.edge) = (panel, screen, gap, minimumGap, edge)
        }

        /// 挨得太近也算挡住。
        func blocks(_ content: CGRect) -> Bool { content.insetBy(dx: -gap, dy: -gap).intersects(panel) }

        /// 横排让到面板下面，竖排和列表太高，让到旁边。
        func offset(for content: CGRect, isTall: Bool) -> CGVector {
            if isTall {
                let x = content.midX < panel.midX ? panel.minX - gap - content.width : panel.maxX + gap
                return CGVector(dx: min(max(x, screen.minX + edge), screen.maxX - edge - content.width) - content.minX, dy: 0)
            }
            return CGVector(dx: 0, dy: max(panel.minY - gap - content.height, screen.minY + edge) - content.minY)
        }

        /// 面板要往上挪多少，下面才放得下 `height` 高的歌词。按最小距离算，面板才尽量居中。不会挪出屏幕顶。
        func lift(forHeight height: CGFloat) -> CGFloat {
            max(0, min(edge + height + minimumGap - (panel.minY - screen.minY), screen.maxY - edge - panel.maxY))
        }
    }

    /// 歌词浮到遮罩上面，不躲鼠标，暂停也不收起；被主界面挡住时让开。
    /// 返回主界面要往上挪多少，歌词才有地方可让，通常是 0。
    public func enterSpotlight(level: NSWindow.Level, avoiding obstacle: Obstacle) -> CGFloat {
        isMovable = false
        isAligning = false
        isInSpotlight = true
        panel.level = level
        stage.isInSpotlight = true
        var (obstacle, lift) = (obstacle, CGFloat.zero)
        // 主界面打开后不再动，所以按最高的歌词留地方。窗口正好是按最高的歌词开的。
        let tallest = home.insetBy(dx: stage.margin, dy: stage.margin)
        if panel.isVisible, !style.isTall, obstacle.blocks(tallest) {
            lift = obstacle.lift(forHeight: tallest.height).rounded(.up)
            obstacle.panel.origin.y += lift
        }
        self.obstacle = obstacle
        moveIfBlocked(animated: true)
        updateHover()
        return lift
    }

    /// 主界面开始关闭，歌词回原位。遮罩还没褪完，所以层级先不变。
    public func returnHome() {
        obstacle = nil
        moveIfBlocked(animated: true)
    }

    /// 遮罩已经消失，一切照旧。
    public func leaveSpotlight() {
        isInSpotlight = false
        panel.level = .statusBar
        stage.isInSpotlight = false
        updateHover()
    }

    private func moveIfBlocked(animated: Bool) {
        var frame = home
        if let obstacle {
            let content = stage.contentFrame.offsetBy(dx: home.minX, dy: home.minY)
            let isEmpty = stage.contentFrame.isEmpty
            // 让开之后就不再回去，免得长短句交替时跳来跳去。
            isAvoiding = isAvoiding || (!isEmpty && obstacle.blocks(content))
            if isAvoiding {
                // 间奏时没有歌词，停在让开的地方等下一句。
                if isEmpty, animated { return }
                let offset = isEmpty
                    ? CGVector(dx: target.minX - home.minX, dy: target.minY - home.minY)
                    : obstacle.offset(for: content, isTall: style.isTall)
                frame = home.offsetBy(dx: offset.dx.rounded(), dy: offset.dy.rounded())
            }
        } else {
            isAvoiding = false
        }
        guard frame != target else { return }
        target = frame
        let isAnimated = animated && panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            // 与换行滚动同样的节奏，句子变高时上边缘才不会晃。
            context.duration = isAnimated ? 0.25 : 0
            context.timingFunction = CALayer.scrollCurve
            panel.animator().setFrame(frame, display: true)
        }
        // 上面零时长的动画用来顶掉还没走完的移动，否则它会把窗口带回旧位置。
        if !isAnimated { panel.setFrame(frame, display: true) }
    }

    // MARK: 鼠标经过时让开

    /// 窗口不接收鼠标，所以只能监听全局移动；只在有歌词显示时监听。
    private func updateHover() {
        let isInteractive = !isInSpotlight && (isMovable || isAligning || style.mode == .list) && !stage.contentFrame.isEmpty
        if panel.ignoresMouseEvents == isInteractive { panel.ignoresMouseEvents = !isInteractive }
        if !isInteractive { hover(at: nil) }
        let watches = style.hidesUnderMouse && panel.isVisible && !isInteractive && !isInSpotlight && !stage.contentFrame.isEmpty
        if watches, hoverMonitor == nil {
            hoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateHover() }
            }
        } else if !watches, let monitor = hoverMonitor {
            NSEvent.removeMonitor(monitor)
            hoverMonitor = nil
        }
        let content = stage.contentFrame.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
        let isHovered = watches && content.contains(NSEvent.mouseLocation)
        guard isHovered != self.isHovered else { return }
        self.isHovered = isHovered
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = isHovered ? 0 : 1
        }
    }

    // MARK: 点和指

    private func hover(at point: CGPoint?) {
        stage.hover(at: point)
        let word = isAligning ? point.flatMap(stage.word) : nil
        withoutActions {
            underline.removeFromSuperlayer()
            guard let word else { return }
            word.layer.addSublayer(underline)
            underline.frame = word.underline
        }
    }

    private func click(at point: CGPoint, hostTime: TimeInterval) {
        if isAligning {
            if let word = stage.word(at: point) { onPickWord?(word.start, hostTime) }
        } else if let line = stage.line(at: point) {
            onPickLine?(line)
        }
    }

    private func reportAlignment(isAnimated: Bool) {
        guard isAligning, let screen = NSScreen.screens.first(where: { $0.frame.intersects(home) }) else { return }
        // 什么都没显示时，留在用户选定的位置旁边。
        let content = stage.contentFrame.isEmpty ? CGRect(origin: stage.anchor, size: .zero) : stage.contentFrame
        onAlignmentLayout?(content.offsetBy(dx: home.minX, dy: home.minY), screen.frame, isAnimated)
    }

    // MARK: 位置

    /// 窗口始终整个留在屏幕内，歌词中心可以在窗口里偏向一边，这样靠边时长句也不会出屏。
    private func place(center: CGPoint, on screen: NSScreen) {
        let size = stage.size(fitting: CGSize(width: screen.frame.width * 0.9, height: screen.frame.height * 0.9))
        let origin = CGPoint(
            x: min(max(center.x - size.width / 2, screen.frame.minX), screen.frame.maxX - size.width).rounded(),
            y: min(max(center.y - size.height / 2, screen.frame.minY), screen.frame.maxY - size.height).rounded())
        home = CGRect(origin: origin, size: size)
        // 先按新的大小排好歌词，知道它占多大，窗口才能一次放对，不会先回原位再让开。
        stage.view.frame = CGRect(origin: .zero, size: size)
        stage.anchor = CGPoint(x: center.x - origin.x, y: center.y - origin.y)
        stage.view.needsLayout = true
        stage.view.layoutSubtreeIfNeeded()
        moveIfBlocked(animated: false)
        updateHover()
        reportAlignment(isAnimated: false)
    }

    /// 几种外观形状差得远，各记各的位置。
    private func placementKey(for style: OverlayStyle) -> String {
        switch style.mode {
        case .classic: style.isVertical ? "overlayPlacement.vertical" : "overlayPlacement"
        case .list: "overlayPlacement.list"
        case .ticker: "overlayPlacement.ticker"
        }
    }

    /// 没有拖动过时的中心。
    private func defaultCenter(on screen: NSScreen) -> CGPoint {
        let (whole, visible) = (screen.frame, screen.visibleFrame)
        if style.mode == .classic {
            return style.isVertical
                ? CGPoint(x: whole.minX + whole.width * 0.9, y: visible.midY) : CGPoint(x: visible.midX, y: visible.minY + visible.height * 0.1)
        }
        // 底边离屏幕底 88 点，程序坞更高时再往上让。
        let height = stage.size(fitting: whole.size).height - stage.margin * 2
        return CGPoint(
            x: whole.minX + whole.width * (style.mode == .list ? 0.83 : 0.5), y: max(whole.minY + 88, visible.minY + 8) + height / 2)
    }

    private func restorePlacement() {
        let saved = defaults.data(forKey: placementKey(for: style)).flatMap { try? JSONDecoder().decode(Placement.self, from: $0) }
        // 记住的显示器拔掉时暂用主屏，但不改记录，插回来就回到原处。
        guard let screen = NSScreen.screens.first(where: { $0.uuid == saved?.display }) ?? NSScreen.screens.first else { return }
        let center = if let saved {
            CGPoint(x: screen.frame.minX + saved.x * screen.frame.width, y: screen.frame.minY + saved.y * screen.frame.height)
        } else {
            defaultCenter(on: screen)
        }
        place(center: center, on: screen)
    }

    /// `offset` 是鼠标移动的距离，`mouse` 是它现在的屏幕坐标。
    private func drag(to offset: CGVector, mouse: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? panel.screen,
              let display = screen.uuid else { return }
        if offset == .zero { dragStart = CGPoint(x: panel.frame.minX + stage.contentFrame.midX, y: panel.frame.minY + stage.contentFrame.midY) }
        var center = CGPoint(x: dragStart.x + offset.dx, y: dragStart.y + offset.dy)
        if abs(center.x - screen.frame.midX) < 8 { center.x = screen.frame.midX }
        place(center: center, on: screen)
        let placement = Placement(
            display: display,
            x: (center.x - screen.frame.minX) / screen.frame.width,
            y: (center.y - screen.frame.minY) / screen.frame.height)
        defaults.set(try? JSONEncoder().encode(placement), forKey: placementKey(for: style))
    }

    private var dragStart = CGPoint.zero
}

/// 分清点和拖。拖动换成屏幕坐标里的位移：窗口会跟着动，所以不能用窗口坐标。
private final class PointerView: NSView {
    var onDrag: ((_ offset: CGVector, _ mouse: CGPoint) -> Void)?
    var onHover: ((CGPoint?) -> Void)?
    /// 时刻是按下的那一刻，与 `CACurrentMediaTime()` 同一个时钟。
    var onClick: ((_ point: CGPoint, _ hostTime: TimeInterval) -> Void)?
    /// 鼠标在窗口里的位置。
    private(set) var mouse: CGPoint?
    private var press = (mouse: CGPoint.zero, hostTime: 0.0)
    private var isDragging = false
    /// 移动超过这么远才算拖。
    private static let slack: CGFloat = 4

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    override func hitTest(_ point: NSPoint) -> NSView? { self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func moved(to point: CGPoint?) {
        mouse = point
        onHover?(point)
    }

    override func mouseEntered(with event: NSEvent) { moved(to: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { moved(to: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { moved(to: nil) }

    override func mouseDown(with event: NSEvent) {
        press = (NSEvent.mouseLocation, event.timestamp)
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        let offset = CGVector(dx: mouse.x - press.mouse.x, dy: mouse.y - press.mouse.y)
        if !isDragging {
            guard hypot(offset.dx, offset.dy) >= Self.slack else { return }
            isDragging = true
            moved(to: nil)
            onDrag?(.zero, press.mouse)
        }
        onDrag?(offset, mouse)
    }

    override func mouseUp(with event: NSEvent) {
        if !isDragging { onClick?(event.locationInWindow, press.hostTime) }
        moved(to: event.locationInWindow)
        isDragging = false
    }
}

private extension NSScreen {
    /// 重启和重新插拔后不变。
    var uuid: String? {
        guard let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
