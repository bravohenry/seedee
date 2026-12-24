import AppKit
import LyricsCore

/// 不带隐式动画的图层，要动时明确地写出来。
final class PanelLayer: CALayer {
    override func action(forKey event: String) -> (any CAAction)? { nil }

    func show(_ sprite: Sprite, at origin: CGPoint = .zero) {
        contents = sprite.image
        if let image = sprite.image, sprite.frame.width > 0 { contentsScale = CGFloat(image.width) / sprite.frame.width }
        bounds = CGRect(origin: .zero, size: sprite.frame.size)
        // 旋转中的图层不能设 frame。
        position = CGPoint(
            x: origin.x + sprite.frame.minX + sprite.frame.width * anchorPoint.x,
            y: origin.y + sprite.frame.minY + sprite.frame.height * anchorPoint.y)
    }

    /// 换成同样大小的另一张图。
    func crossfade(to image: CGImage?, duration: TimeInterval) {
        let fade = CABasicAnimation(keyPath: "contents")
        fade.fromValue = contents
        fade.duration = duration
        contents = image
        add(fade, forKey: "contents")
    }

    /// 从此刻的样子过渡到新值，中途改变也不会跳。
    func animate(_ keyPath: String, to value: Any, duration: TimeInterval, curve: CAMediaTimingFunction = CAMediaTimingFunction(name: .easeOut)) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = (presentation() ?? self).value(forKeyPath: keyPath)
        animation.duration = duration
        animation.timingFunction = curve
        setValue(value, forKeyPath: keyPath)
        add(animation, forKey: keyPath)
    }
}

/// 面板上能操作的东西。自己不画，样子都在 `layers` 里，由面板放到同一块画布上。
/// 坐标原点在左上角。
class PanelControl: NSView {
    let art: PanelArt
    fileprivate(set) var layers: [PanelLayer] = []
    var isEnabled = true { didSet { if isEnabled != oldValue { enabledChanged() } } }
    var onFocus: ((PanelControl, Bool) -> Void)?
    /// 键盘选中时框的圆角。
    var focusRadius: CGFloat { 0.5 }

    init(_ frame: CGRect, art: PanelArt, label: String, role: NSAccessibility.Role) {
        self.art = art
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(role)
        setAccessibilityLabel(label)
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    fileprivate func enabledChanged() {
        setAccessibilityEnabled(isEnabled)
        if !isEnabled, window?.firstResponder === self { window?.makeFirstResponder(superview) }
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// 用键盘才选中，鼠标点一下不出现框。
    override var acceptsFirstResponder: Bool {
        guard isEnabled else { return false }
        return switch NSApp.currentEvent?.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: false
        default: true
        }
    }
    override func becomeFirstResponder() -> Bool {
        onFocus?(self, true)
        return true
    }
    override func resignFirstResponder() -> Bool {
        onFocus?(self, false)
        return true
    }

    /// 从圆心看，手指转过了多少度，顺时针为正。
    fileprivate func angle(of event: NSEvent) -> CGFloat {
        let point = convert(event.locationInWindow, from: nil)
        return atan2(point.y - bounds.midY, point.x - bounds.midX) * 180 / .pi
    }
    fileprivate static func turn(from old: CGFloat, to new: CGFloat) -> CGFloat { remainder(new - old, 360) }
}

/// 会按下去的键：按住再松开才算，拖出去就不算；空格和回车也能按。样子由子类画。
class PanelButton: PanelControl {
    private let press: () -> Void
    private let sounds: PanelSounds?
    private(set) var isHovered = false { didSet { if isHovered != oldValue { redraw(animated: true) } } }
    private(set) var isPressed = false { didSet { if isPressed != oldValue { redraw(animated: true) } } }
    private var isHeld = false
    var state: PanelArt.KeyState { !isEnabled ? .disabled : isPressed ? .pressed : isHovered ? .hovered : .normal }

    init(_ frame: CGRect, art: PanelArt, sounds: PanelSounds?, label: String, role: NSAccessibility.Role = .button, press: @escaping () -> Void) {
        (self.press, self.sounds) = (press, sounds)
        super.init(frame, art: art, label: label, role: role)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    func redraw(animated: Bool) {}

    override fileprivate func enabledChanged() {
        super.enabledChanged()
        (isPressed, isHeld) = (false, false)
        redraw(animated: true)
    }

    private func hold() {
        guard isEnabled, !isHeld else { return }
        (isHeld, isPressed) = (true, true)
        sounds?.press()
    }

    private func letGo(performs: Bool) {
        guard isHeld else { return }
        (isHeld, isPressed) = (false, false)
        sounds?.release()
        if performs { press() }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { hold() }
    override func mouseDragged(with event: NSEvent) {
        if isHeld { isPressed = bounds.contains(convert(event.locationInWindow, from: nil)) }
    }
    override func mouseUp(with event: NSEvent) { letGo(performs: isPressed) }

    override func keyDown(with event: NSEvent) {
        guard Self.presses(event) else { return super.keyDown(with: event) }
        if !event.isARepeat { hold() }
    }
    override func keyUp(with event: NSEvent) { if Self.presses(event) { letGo(performs: true) } }
    override func resignFirstResponder() -> Bool {
        letGo(performs: false)
        return super.resignFirstResponder()
    }
    /// 空格和回车。
    static func presses(_ event: NSEvent) -> Bool { [36, 49, 76].contains(event.keyCode) && event.modifierFlags.isDisjoint(with: [.command, .control, .option]) }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        press()
        return true
    }
}

/// 一块方黑槽，里面一块会按下去的键帽。
final class PanelKey: PanelButton {
    var face: PanelArt.Face { didSet { if face != oldValue { redraw(animated: true) } } }
    private let tone: PanelArt.Tone
    private let isSmall: Bool
    private let slot = PanelLayer(), cap = PanelLayer()

    init(
        _ tone: PanelArt.Tone, _ face: PanelArt.Face, at origin: CGPoint, isSmall: Bool = false, art: PanelArt, sounds: PanelSounds,
        label: String, role: NSAccessibility.Role = .button, press: @escaping () -> Void
    ) {
        (self.tone, self.face, self.isSmall) = (tone, face, isSmall)
        let side: CGFloat = isSmall ? 30 : 40
        super.init(CGRect(origin: origin, size: CGSize(width: side, height: side)), art: art, sounds: sounds, label: label, role: role, press: press)
        layers = [slot, cap]
        redraw(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    override func redraw(animated: Bool) {
        let (slotSprite, capSprite) = (art.slot(tone, isSmall: isSmall, isPressed: state == .pressed), art.cap(tone, isSmall: isSmall, face, state))
        let origin = state == .pressed ? art.snapped(CGPoint(x: frame.minX + 0.5, y: frame.minY + (art.isDark ? 1.5 : 0.8))) : frame.origin
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            slot.show(slotSprite, at: frame.origin)
            return cap.show(capSprite, at: origin)
        }
        slot.crossfade(to: slotSprite.image, duration: 0.06)
        cap.crossfade(to: capSprite.image, duration: 0.06)
        cap.animate("position", to: CGPoint(x: origin.x + capSprite.frame.midX, y: origin.y + capSprite.frame.midY), duration: 0.06)
    }
}

/// 点字对齐工具条上的一格：方格里一颗圆帽。
final class BarKey: PanelButton {
    var icon: String { didSet { if icon != oldValue { redraw(animated: true) } } }
    private let tone: PanelArt.BarTone
    private let tile = PanelLayer(), cap = PanelLayer()
    override var focusRadius: CGFloat { 1.5 }

    init(_ tone: PanelArt.BarTone, _ icon: String, at origin: CGPoint, art: PanelArt, label: String, press: @escaping () -> Void) {
        (self.tone, self.icon) = (tone, icon)
        super.init(CGRect(origin: origin, size: CGSize(width: 40, height: 40)), art: art, sounds: nil, label: label, press: press)
        layers = [tile, cap]
        tile.show(art.barTile(tone), at: origin)
        redraw(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    override func redraw(animated: Bool) {
        let sprite = art.barCap(tone, icon, state)
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return cap.show(sprite, at: frame.origin) }
        cap.crossfade(to: sprite.image, duration: 0.06)
    }
}

/// 凹坑里的小帽。12 度一格，能拖、能滚、能用方向键，双击回到零。
final class PanelKnob: PanelControl {
    /// 转过几格，顺时针为正。
    var onTurn: ((Int) -> Void)?
    var onReset: (() -> Void)?
    private let bowl = PanelLayer(), pointer = PanelLayer()
    private var lastAngle: CGFloat = 0
    private var pending: CGFloat = 0
    override var focusRadius: CGFloat { 20 }

    init(at origin: CGPoint, art: PanelArt, label: String) {
        super.init(CGRect(origin: origin, size: CGSize(width: 40, height: 40)), art: art, label: label, role: .slider)
        layers = [bowl, pointer]
        bowl.show(art.knobBowl, at: origin)
        pointer.show(art.knobPointer, at: origin)
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    func point(at degrees: CGFloat) { pointer.setAffineTransform(CGAffineTransform(rotationAngle: degrees * .pi / 180)) }

    override fileprivate func enabledChanged() {
        super.enabledChanged()
        layers.forEach { $0.opacity = isEnabled ? 1 : 0.32 }
    }

    private func turn(by steps: CGFloat) {
        pending += steps
        let whole = pending.rounded(.towardZero)
        pending -= whole
        if whole != 0 { onTurn?(Int(whole)) }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if event.clickCount == 2 { onReset?() }
        (lastAngle, pending) = (angle(of: event), 0)
    }
    override func mouseDragged(with event: NSEvent) {
        guard isEnabled else { return }
        let new = angle(of: event)
        turn(by: Self.turn(from: lastAngle, to: new) / 12)
        lastAngle = new
    }
    override func scrollWheel(with event: NSEvent) {
        guard isEnabled else { return }
        // 普通滚轮报的是行数，一下走一格。
        turn(by: event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 30 : event.scrollingDeltaY.sign == .minus ? -1 : event.scrollingDeltaY > 0 ? 1 : 0)
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 124, 126: onTurn?(1)
        case 123, 125: onTurn?(-1)
        default: super.keyDown(with: event)
        }
    }
    override func accessibilityPerformIncrement() -> Bool { onTurn?(1); return true }
    override func accessibilityPerformDecrement() -> Bool { onTurn?(-1); return true }
}

/// 左右拨动的开关。
final class PanelSwitch: PanelControl {
    var onToggle: (() -> Void)?
    private(set) var isOn = false
    private let slot = PanelLayer(), lever = PanelLayer()

    init(at origin: CGPoint, isOn: Bool, art: PanelArt, label: String) {
        self.isOn = isOn
        super.init(CGRect(origin: origin, size: CGSize(width: 40, height: 20)), art: art, label: label, role: .checkBox)
        setAccessibilitySubrole(.switch)
        layers = [slot, lever]
        slot.show(art.switchSlot(isOn: isOn), at: origin)
        lever.show(art.switchLever, at: leverOrigin)
        setAccessibilityValue(isOn)
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    private var leverOrigin: CGPoint { CGPoint(x: frame.minX + (isOn ? 21 : 2), y: frame.minY + 2) }

    func set(_ isOn: Bool) {
        guard isOn != self.isOn else { return }
        self.isOn = isOn
        setAccessibilityValue(isOn)
        slot.crossfade(to: art.switchSlot(isOn: isOn).image, duration: 0.16)
        let sprite = art.switchLever
        let position = CGPoint(x: leverOrigin.x + sprite.frame.midX, y: leverOrigin.y + sprite.frame.midY)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            lever.position = position
        } else {
            lever.animate("position", to: position, duration: 0.16, curve: MainPanelDesign.curve)
        }
    }

    /// 槽只有 20 点高，上下多留一点好点中。
    override func hitTest(_ point: NSPoint) -> NSView? { frame.insetBy(dx: 0, dy: -8).contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) { onToggle?() }
    override func keyDown(with event: NSEvent) {
        guard PanelButton.presses(event) else { return super.keyDown(with: event) }
        if !event.isARepeat { onToggle?() }
    }
    override func accessibilityPerformPress() -> Bool { onToggle?(); return true }
}

/// 碟。放歌时转，拖着转就是找位置，一圈 12 秒。封面跟着转，光和影不转。
final class PanelDisc: PanelControl {
    /// 手指转过的度数。
    var onScrub: ((CGFloat) -> Void)?
    var onRelease: (() -> Void)?
    /// 方向键：前进或后退几秒。
    var onSkip: ((TimeInterval) -> Void)?
    static let degreesPerSecond = 30.0
    override var focusRadius: CGFloat { 142 }

    private let dropShadow = PanelLayer(), sheen = PanelLayer(), fan = PanelLayer(), light = PanelLayer(), print = PanelLayer()
    private var disc = PanelLayer()
    private(set) var face: PanelArt.DiscFace?
    private var spin: (clock: PlaybackClock, base: Double)?
    private var lastAngle: CGFloat = 0
    private var isHeld = false

    init(art: PanelArt, label: String) {
        super.init(art.snapped(PanelArt.discFrame), art: art, label: label, role: .slider)
        // 碟面单独放一层，换碟面时新旧两张都在光的下面。
        let faces = PanelLayer()
        faces.frame = CGRect(origin: .zero, size: PanelArt.size)
        layers = [dropShadow, faces, sheen, fan, light, print]
        faces.addSublayer(disc)
        for (layer, sprite) in [(dropShadow, art.discShadow), (sheen, art.discSheen), (fan, art.discFan), (light, art.discLight)] {
            layer.show(sprite, at: frame.origin)
        }
        print.opacity = 0
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    func printTotal(_ total: String?) { print.show(art.discPrint(total: total), at: frame.origin) }

    /// 换碟面。旧的停在原来的角度淡出，新的在下面已经摆正。
    func show(_ new: PanelArt.DiscFace) {
        guard new != face else { return }
        let (isFirst, old) = (face == nil, disc)
        face = new
        let next = PanelLayer()
        next.minificationFilter = .trilinear
        next.show(art.disc(new), at: frame.origin)
        old.superlayer?.insertSublayer(next, below: old)
        disc = next
        spin = nil
        let (isBlank, isBlue) = (new == .silver, new == .blue)
        guard !isFirst else {
            old.removeFromSuperlayer()
            (fan.opacity, print.opacity) = (isBlank ? 1 : 0, isBlue ? 1 : 0)
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { old.removeFromSuperlayer() } }
        if let angle = old.presentation()?.value(forKeyPath: "transform.rotation.z") {
            old.removeAnimation(forKey: "spin")
            old.setValue(angle, forKeyPath: "transform.rotation.z")
        }
        old.animate("opacity", to: 0, duration: MainPanelDesign.opening.duration)
        CATransaction.commit()
        fan.animate("opacity", to: isBlank ? 1 : 0, duration: MainPanelDesign.opening.duration)
        print.animate("opacity", to: isBlue ? 1 : 0, duration: 0.16)
    }

    /// 角度由播放位置算出：`base` 加上每秒 30 度。播放时交给系统匀速转，本应用不逐帧工作。
    func turn(with clock: PlaybackClock, base: Double) {
        guard spin?.clock != clock || spin?.base != base else { return }
        spin = (clock, base)
        disc.removeAnimation(forKey: "spin")
        let angle = (base + clock.position(at: CACurrentMediaTime()) * Self.degreesPerSecond).truncatingRemainder(dividingBy: 360) * .pi / 180
        disc.setValue(angle, forKeyPath: "transform.rotation.z")
        guard clock.rate > 0 else { return }
        let animation = CABasicAnimation(keyPath: "transform.rotation.z")
        animation.fromValue = angle
        animation.toValue = angle + 2 * .pi
        animation.duration = 360 / Self.degreesPerSecond / clock.rate
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // 高刷屏上不为它多花一倍的电。
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        disc.add(animation, forKey: "spin")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        hypot(point.x - frame.midX, point.y - frame.midY) <= frame.width / 2 ? self : nil
    }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .openHand) } }
    override fileprivate func enabledChanged() {
        super.enabledChanged()
        window?.invalidateCursorRects(for: self)
    }
    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isHeld = true
        lastAngle = angle(of: event)
        NSCursor.closedHand.push()
    }
    override func mouseDragged(with event: NSEvent) {
        guard isHeld else { return }
        let new = angle(of: event)
        onScrub?(Self.turn(from: lastAngle, to: new))
        lastAngle = new
    }
    override func mouseUp(with event: NSEvent) {
        guard isHeld else { return }
        isHeld = false
        NSCursor.pop()
        onRelease?()
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 124: onSkip?(2)
        case 123: onSkip?(-2)
        default: super.keyDown(with: event)
        }
    }
    override func accessibilityPerformIncrement() -> Bool { onSkip?(2); return true }
    override func accessibilityPerformDecrement() -> Bool { onSkip?(-2); return true }
}
