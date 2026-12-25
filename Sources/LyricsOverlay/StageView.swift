import AppKit
import LyricsCore

/// 歌词外观的底：一块透明的视图，大小或屏幕倍数变了就通知。
final class StageView: NSView {
    var onLayout: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        onLayout?()
    }
}

func withoutActions(_ body: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    body()
    CATransaction.commit()
}

extension CALayer {
    /// 接下来对这一层和里面的改动，整体淡入。
    func dissolve(duration: TimeInterval) {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = duration
        add(fade, forKey: "dissolve")
    }

    /// 换行滚动的节奏。
    static var scrollCurve: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1) }

    /// `scrollCurve` 在 `time`（0 到 1）走到了哪里。
    static func scrollProgress(at time: Double) -> Double {
        // x(t) = 3·0.4·t(1-t)² + 3·0.2·t²(1-t) + t³，单调，二分就够。
        var (low, high) = (0.0, 1.0)
        for _ in 0..<20 {
            let t = (low + high) / 2, u = 1 - t
            if 1.2 * t * u * u + 0.6 * t * t * u + t * t * t < time { low = t } else { high = t }
        }
        let t = (low + high) / 2
        return 3 * t * t * (1 - t) + t * t * t
    }

    /// 从此刻的样子过渡到新值，中途改变也不会跳。
    func ease(_ keyPath: String, to value: Any, duration: TimeInterval, curve: CAMediaTimingFunction = CALayer.scrollCurve, isAnimated: Bool = true) {
        let old = (presentation() ?? self).value(forKeyPath: keyPath)
        setValue(value, forKeyPath: keyPath)
        guard isAnimated else { return removeAnimation(forKey: keyPath) }
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = old
        animation.duration = duration
        animation.timingFunction = curve
        add(animation, forKey: keyPath)
    }

    static let slideDuration: TimeInterval = 0.55

    /// 换句时用：已经放到新位置，再从 `offset` 之外弹着滑回来，`order` 越大越晚动身。
    /// 叠加在位置上，前一次还没停又换句时，两段动作接着走，不会顿。
    func slide(from offset: CGFloat, order: Int) {
        guard offset != 0 else { return }
        let spring = CASpringAnimation(perceptualDuration: Self.slideDuration, bounce: 0.12)
        spring.keyPath = "position.y"
        (spring.fromValue, spring.toValue, spring.isAdditive) = (offset, 0, true)
        spring.beginTime = convertTime(CACurrentMediaTime(), from: nil) + Double(min(order, 8)) * 0.045
        spring.fillMode = .backwards
        add(spring, forKey: nil)
    }

    /// 让一个数值跟着歌曲走：`stops` 是播放到某个时刻应有的值。一次性排成关键帧，由系统渲染进程执行。
    /// 时钟变化（拖动、暂停、校准）时重新调用即可。
    func follow(_ clock: PlaybackClock, _ keyPath: String, _ stops: [(time: TimeInterval, value: CGFloat)], now: TimeInterval) {
        removeAnimation(forKey: keyPath)
        guard let first = stops.first, let last = stops.last, last.time > first.time else { return }
        guard let begin = clock.hostTime(at: first.time) else {
            return setValue(Self.interpolate(stops, at: clock.position(at: now)), forKeyPath: keyPath)
        }
        let span = last.time - first.time
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = stops.map(\.value)
        animation.keyTimes = stops.map { NSNumber(value: ($0.time - first.time) / span) }
        animation.beginTime = convertTime(begin, from: nil)
        animation.duration = span / clock.rate
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        // 高刷屏上不为它多花一倍的电。
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        setValue(last.value, forKeyPath: keyPath)
        add(animation, forKey: keyPath)
    }

    private static func interpolate(_ stops: [(time: TimeInterval, value: CGFloat)], at time: TimeInterval) -> CGFloat {
        guard let after = stops.firstIndex(where: { $0.time > time }) else { return stops.last!.value }
        guard after > 0 else { return stops[0].value }
        let (from, to) = (stops[after - 1], stops[after])
        return from.value + (to.value - from.value) * CGFloat((time - from.time) / (to.time - from.time))
    }
}
