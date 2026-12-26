// 接在 PanelArt.swift 后面：DMG 窗口的背景，用主面板的零件拼成。单位是访达窗口里的点。
extension PanelArt {
    static let dmgSize = CGSize(width: 640, height: 440) // 窗口内容高 400，多画 40 点，标题栏高度变了也不露底

    func dmgFace(tube: CGImage?) -> CGImage? {
        Painter.image(CGRect(origin: .zero, size: Self.dmgSize), scale: scale) { painter in
            let whole = CGRect(origin: .zero, size: Self.dmgSize), cg = painter.context
            painter.box(whole, fills: [
                .linear(160, [(0, Ink(0xFAFAFA)), (0.26, Ink(0xF5F5F5)), (0.6, Ink(0xEEEEEE)), (1, Ink(0xE4E4E5))]), sand,
            ].compactMap(\.self))
            func zoomed(_ k: CGFloat, at p: CGPoint, _ draw: () -> Void) {
                cg.saveGState(); cg.translateBy(x: p.x, y: p.y); cg.scaleBy(x: k, y: k); draw(); cg.restoreGState()
            }
            for (x, y) in [(18, 18), (607, 18), (18, 367), (607, 367)] as [(CGFloat, CGFloat)] {
                zoomed(1.25, at: CGPoint(x: x, y: y)) { washer(painter, .zero) }
            }
            // 两个放图标的凹槽。访达里的文件名可能是黑字也可能是白字，中灰底两种都看得清
            for x in [64, 408] as [CGFloat] {
                painter.box(CGRect(x: x, y: 88, width: 168, height: 204), radius: 2,
                    fills: [.linear(170, [(0, Ink(0x727175)), (0.3, Ink(0x7D7C80)), (1, Ink(0x868589))]), sand].compactMap(\.self),
                    shadows: [
                        .inner(0, 0, 0, 0.5, dim(0.5)), .inner(0.6, 1.5, 1.5, 0, dim(0.45)), .inner(2.5, 7, 12, 0, dim(0.3)),
                        .outer(0, 0, 0, 0.5, dim(0.2)), .outer(0, 1, 0, 0.5, .white(0.9)),
                    ])
            }
            // 中间是抓手光标，自己画的，没有用系统光标的图。右边刻线带箭头，指明往哪边拖
            for x in [244, 360] as [CGFloat] {
                painter.fill(CGRect(x: x, y: 169.5, width: 36, height: 1), .color(Ink(0x161617, 0.8)))
                painter.fill(CGRect(x: x, y: 170.5, width: 36, height: 0.5), .color(.white(0.9)))
            }
            cg.saveGState()
            cg.setLineWidth(1); cg.setLineCap(.round); cg.setLineJoin(.round)
            cg.setStrokeColor(CGColor(srgbRed: 0.086, green: 0.086, blue: 0.09, alpha: 0.85))
            cg.addLines(between: [CGPoint(x: 391, y: 165), CGPoint(x: 396, y: 170), CGPoint(x: 391, y: 175)]); cg.strokePath()
            cg.restoreGState()
            let k: CGFloat = 1.58
            zoomed(k, at: CGPoint(x: 320 - 14.9 * k, y: 170 - 15.5 * k)) { Self.hand(cg) }
            // 数码管
            let window = CGRect(x: 456, y: 32, width: 120, height: 36)
            painter.box(window, fills: [.color(.black())], shadows: [.outer(0, 0, 0, 0.5, .black(0.55)), .outer(0, 1, 0, 0.5, .white(0.8))])
            if let tube { painter.drawUpright(tube, in: window) }
            painter.box(window, shadows: [.inner(0, 1, 2, 0, .black(0.8))])
            @MainActor func write(_ text: String, _ size: CGFloat, at p: CGPoint, light: Bool = false, ink: Ink = Ink(0x111112), isTrailing: Bool = false) {
                let style = TextStyle(font: content(size, light: light), lineHeight: size * 1.4, tracking: size * 0.02, ink: ink)
                etch(painter, text, style, at: CGPoint(x: isTrailing ? p.x - TextStyle.width(style.line(text)) : p.x, y: p.y))
            }
            write("Seedee", 17, at: CGPoint(x: 64, y: 47))
            write("Desktop lyrics for Mac", 11, at: CGPoint(x: 64, y: 65))
            let soft = Ink(0x3E3E41)
            write("Drag Seedee into Applications", 11, at: CGPoint(x: 64, y: 324))
            write("把 Seedee 拖进“应用程序”", 11, at: CGPoint(x: 64, y: 342), ink: soft)
            write("First launch: Privacy & Security › Open Anyway", 11, at: CGPoint(x: 576, y: 324), isTrailing: true)
            write("第一次打开：隐私与安全性 › 仍要打开", 11, at: CGPoint(x: 576, y: 342), ink: soft, isTrailing: true)
        }
    }

    /// 抓手光标，画在 32×32 的格子里：先描所有轮廓，再填白，手指之间自然留出黑缝
    private static func hand(_ cg: CGContext) {
        func limb(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ width: CGFloat) -> CGPath {
            let line = CGMutablePath(); line.move(to: CGPoint(x: a.0, y: a.1)); line.addLine(to: CGPoint(x: b.0, y: b.1))
            return line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
        }
        // 手掌往手腕收窄
        let palm = CGMutablePath()
        palm.move(to: CGPoint(x: 9, y: 16)); palm.addLine(to: CGPoint(x: 25, y: 16))
        palm.addCurve(to: CGPoint(x: 21.4, y: 27), control1: CGPoint(x: 25, y: 21.5), control2: CGPoint(x: 24.2, y: 27))
        palm.addLine(to: CGPoint(x: 13.6, y: 27))
        palm.addCurve(to: CGPoint(x: 9, y: 16), control1: CGPoint(x: 10.6, y: 27), control2: CGPoint(x: 9, y: 22)); palm.closeSubpath()
        let limbs = [
            limb((11.1, 18), (9.6, 8.2), 4), limb((15, 18), (14.6, 5.2), 4), limb((19, 18), (19.6, 5.9), 4), limb((23, 18), (24.5, 9.8), 3.6),
            limb((12.4, 23.6), (5.4, 17.6), 4.2),
        ]
        // 指缝：从两指相接处画到同一高度
        let gaps: [(CGFloat, CGFloat)] = [(13, 10.5), (17, 9.5), (21, 11)]
        let ink = CGColor(srgbRed: 0.067, green: 0.067, blue: 0.071, alpha: 1)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -3), blur: 5, color: CGColor(gray: 0, alpha: 0.35))
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        cg.setLineJoin(.round); cg.setLineCap(.round); cg.setStrokeColor(ink); cg.setLineWidth(2.6)
        for path in limbs + [palm] { cg.addPath(path); cg.strokePath() }
        cg.setFillColor(CGColor(gray: 1, alpha: 1))
        for path in limbs + [palm] { cg.addPath(path); cg.fillPath() }
        cg.setLineWidth(1.25)
        for (x, top) in gaps { cg.move(to: CGPoint(x: x, y: top)); cg.addLine(to: CGPoint(x: x, y: 17)); cg.strokePath() }
        cg.endTransparencyLayer(); cg.restoreGState()
    }
}
