import AppKit

/// 歌词的底板：系统的液态玻璃垫底，上面盖一层黑，从上往下淡到没有，再染上封面的颜色。
/// 玻璃用系统没有公开的透镜样式，几乎不糊，边缘会折射背后的画面；公开的两种在 macOS 27 上都是毛玻璃。
/// 系统哪天不认它，就退回公开的透明样式。
/// 玻璃按每一刻的大小重新成形，所以换句伸缩时不会被拉扁。每成形一次都不便宜，所以自己逐帧来，
/// 高刷屏上也只走 60 帧，边没动的那几帧跳过。macOS 26 以前没有这种玻璃，只有一块平的底色。
@MainActor
final class GlassPlate {
    /// 底板透得出背后的内容，字底下要有一圈柔和的深色影子才看得清。半径是点。
    static let textShadow: (opacity: CGFloat, radius: CGFloat) = (0.68, 3.75)

    /// 透镜在系统里的编号。
    private static let lens = 11
    private static let filter = "glassBackground"
    /// 透镜本身一点也不糊，背后的小字会和歌词搅在一起，所以加一点模糊。单位是点。
    private static let blurRadius = 0.75

    private let glass: NSView?
    private let shade = CAGradientLayer()
    private var motion: (from: CGRect, to: CGRect, start: TimeInterval, duration: TimeInterval)?
    private var link: CADisplayLink?
    private var filtered: (layer: CALayer, watch: NSKeyValueObservation)?

    /// 垫在 `content` 下面，两个都放进 `view`。
    init(in view: NSView, under content: CALayer, cornerRadius: CGFloat) {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            if glass.responds(to: Selector(("set_variant:"))) {
                glass.setValue(Self.lens, forKey: "_variant")
            } else {
                glass.style = .clear
            }
            glass.cornerRadius = cornerRadius
            glass.isHidden = true
            glass.alphaValue = 0
            view.addSubview(glass)
            self.glass = glass
        } else {
            glass = nil
        }
        shade.cornerRadius = cornerRadius
        (shade.startPoint, shade.endPoint) = (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0))
        shade.opacity = 0
        // 子视图的图层由 AppKit 排，不能靠添加的先后。
        (shade.zPosition, content.zPosition) = (1, 2)
        view.layer?.addSublayer(shade)
        view.layer?.addSublayer(content)
    }

    /// 玻璃第一次画出来才有滤镜，所以等一会儿。等不到就算了，只是背后清楚一些。
    private func blur(retries: Int = 30) {
        guard let glass else { return }
        guard let layer = glass.layer.flatMap(Self.filteredLayer) else {
            guard retries > 0 else { return }
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in self?.blur(retries: retries - 1) }
        }
        Self.blur(layer)
        guard filtered?.layer !== layer else { return }
        // 换深浅色时，系统会整组换掉滤镜。
        filtered = (layer, layer.observe(\.filters) { layer, _ in
            nonisolated(unsafe) let layer = layer
            MainActor.assumeIsolated { Self.blur(layer) }
        })
    }

    private static func blur(_ layer: CALayer) {
        let path = "filters.\(filter).inputBlur"
        guard layer.value(forKeyPath: path + "Radius") as? Double != blurRadius else { return }
        // 每写一项都会再通知一次。先写半径，再进来时就已经相等，不会没完没了。
        layer.setValue(blurRadius, forKeyPath: path + "Radius")
        for index in 0..<4 { layer.setValue(1, forKeyPath: "\(path)Opacity\(index)") }
    }

    private static func filteredLayer(in layer: CALayer) -> CALayer? {
        if (layer.filters ?? []).contains(where: { ($0 as? NSObject)?.value(forKey: "name") as? String == filter }) { return layer }
        return (layer.sublayers ?? []).lazy.compactMap(filteredLayer).first
    }

    /// `cover` 是封面的颜色，盖在底色上。空表示只有底色。
    func paint(_ color: StyleColor, cover: StyleColor?, duration: TimeInterval = 0) {
        // 浓度都是设置里底板不透明度的几倍。有玻璃时底色往下淡到没有，封面的颜色只淡一点。
        let shares: [(base: Double, cover: Double)] = [(glass == nil ? 1 : 0.993, 0.83), (glass == nil ? 1 : 0, 0.7)]
        let colors = shares.map { share in
            var base = color
            base.alpha *= share.base
            guard var top = cover else { return base.nsColor.cgColor }
            top.alpha = color.alpha * share.cover
            return top.over(base).nsColor.cgColor
        }
        shade.ease("colors", to: colors, duration: duration, isAnimated: duration > 0)
    }

    func move(to frame: CGRect, duration: TimeInterval, isAnimated: Bool) {
        shade.ease("bounds", to: CGRect(origin: .zero, size: frame.size), duration: duration, isAnimated: isAnimated)
        shade.ease("position", to: CGPoint(x: frame.midX, y: frame.midY), duration: duration, isAnimated: isAnimated)
        guard let glass else { return }
        link?.invalidate()
        // 用屏幕的而不用视图的：视图半途撤掉时它也会走完，不会一直留着。
        guard isAnimated, !glass.isHidden, glass.frame != frame,
              let link = glass.window?.screen?.displayLink(target: self, selector: #selector(step)) else { return resize(glass, to: frame) }
        motion = (glass.frame, frame, CACurrentMediaTime(), duration)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let glass, let motion else { return link.invalidate() }
        let time = min(1, (link.targetTimestamp - motion.start) / motion.duration)
        let share = CALayer.scrollProgress(at: time)
        // 对齐到整像素：边没动的那几帧就不用重排玻璃。
        let scale = glass.window?.backingScaleFactor ?? 2
        func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat { ((from + (to - from) * share) * scale).rounded() / scale }
        let (from, to) = (motion.from, motion.to)
        let (left, right) = (mix(from.minX, to.minX), mix(from.maxX, to.maxX))
        let (bottom, top) = (mix(from.minY, to.minY), mix(from.maxY, to.maxY))
        resize(glass, to: CGRect(x: left, y: bottom, width: right - left, height: top - bottom))
        if time == 1 { link.invalidate() }
    }

    private func resize(_ glass: NSView, to frame: CGRect) {
        guard glass.frame != frame else { return }
        glass.frame = frame
        glass.layoutSubtreeIfNeeded()
    }

    func show(_ isVisible: Bool, duration: TimeInterval, isAnimated: Bool) {
        shade.ease("opacity", to: Float(isVisible ? 1 : 0), duration: duration, isAnimated: isAnimated)
        guard let glass else { return }
        if isVisible {
            glass.isHidden = false
            blur()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = isAnimated ? duration : 0
            context.timingFunction = CALayer.scrollCurve
            // 歌词外观的更新都关着隐式动画，玻璃是视图，只能靠它来淡入淡出，所以在这里打开。
            context.allowsImplicitAnimation = isAnimated
            CATransaction.setDisableActions(!isAnimated)
            glass.alphaValue = isVisible ? 1 : 0
        } completionHandler: {
            // 看不见时不让系统继续取背后的画面。
            MainActor.assumeIsolated { if glass.alphaValue == 0 { glass.isHidden = true } }
        }
    }
}
