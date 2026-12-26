// 接在 PanelArt.swift 后面：应用图标，全部用代码画，铺满 824×824 的画布，外形由 main.swift 裁
extension PanelArt {
    /// 光碟衍射的颜色：绕碟心每 10 度一档，从正右方起顺时针；前一列靠近碟心，后一列靠外
    private static let hues: [(UInt32, UInt32)] = [
        (0x84808F, 0x8A8A98), (0xC57F9F, 0xB8909F), (0xF4BE7F, 0xE0BE95), (0xA8B69D, 0xBDC5AC), (0x8E9297, 0x979EA0), (0x868DA6, 0x8F91A2),
        (0x7EBEE4, 0x86B8D8), (0xE0DFCE, 0xD8D8CC), (0xCABAA0, 0xC4B8A4), (0xA6A8AC, 0xA8AAAE), (0x949EAA, 0x98A2AC), (0x9A9EA2, 0x989DA4),
        (0x707F8E, 0x7288A0), (0x44A0D9, 0x31A7DF), (0x4DEAEE, 0x1EF1E0), (0x9FE7B1, 0x84D99B), (0xA2B2BA, 0x9EAAB2), (0x86A6B8, 0x8C98A6),
        (0x2DC0E8, 0x5A97BC), (0x04D3F4, 0x4EA9DC), (0x03F3F4, 0x05BBDF), (0x12F884, 0x02F4C4), (0x86AE9C, 0x5CD46E), (0x9AA8AC, 0x8FA0A4),
        (0x62DE78, 0x6CD070), (0xF8F010, 0xFCDC1C), (0xFDB039, 0xF88E54), (0xF06444, 0xE05A4C), (0xFA5A60, 0xF05460), (0xFD6685, 0xFA58AC),
        (0xEC4B95, 0xE643AC), (0xBF45A2, 0xD040A7), (0xF346B6, 0xFC4BB3), (0xEE6C84, 0xF16989), (0x8F797F, 0xA08088), (0x7F7D83, 0x88868E),
    ]

    /// 一圈一圈的细纹让光沿半径散开，所以颜色只跟角度走，再加上沿半径的细丝和很淡的圈纹。在线性光里混色。
    private func rainbow(side: Int, center: CGPoint) -> CGImage? {
        func linear(_ v: UInt32) -> Double { let c = Double(v & 255) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func parts(_ h: UInt32) -> SIMD3<Double> { SIMD3(linear(h >> 16), linear(h >> 8), linear(h)) }
        let table = Self.hues.map { (parts($0.0), parts($0.1)) }, count = table.count
        func hash(_ n: Int, _ seed: Int) -> Double {
            var x = UInt64(truncatingIfNeeded: n &* 374761393 &+ seed &* 668265263); x = (x ^ (x >> 13)) &* 1274126177; x ^= x >> 16
            return Double(x & 0xFFFF) / 65535 - 0.5
        }
        func noise(_ v: Double, _ period: Int, _ seed: Int) -> Double {
            let i = Int(v.rounded(.down)), f = v - Double(i), s = f * f * (3 - 2 * f)
            func at(_ k: Int) -> Double { hash(period > 0 ? ((k % period) + period) % period : k, seed) }
            return at(i) * (1 - s) + at(i + 1) * s
        }
        let encode: [UInt8] = (0...4096).map { let v = Double($0) / 4096; return UInt8((255 * (v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055)).rounded()) }
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let dx = (Double(x) + 0.5) / Double(side) - center.x, dy = (Double(y) + 0.5) / Double(side) - center.y
                let r = (dx * dx + dy * dy).squareRoot()
                var turn = atan2(dy, dx) / (2 * .pi); if turn < 0 { turn += 1 }
                // 颜色的边界随半径轻轻弯一点
                let spot = (turn + 0.012 * sin((r - 0.35) * 6)) * Double(count) + Double(count), k = Int(spot), f = spot - Double(k)
                func pick(_ j: Int) -> SIMD3<Double> {
                    let (a, b) = table[(j + count) % count], t = min(1, max(0, (r - 0.2) / 0.45))
                    return a * (1 - t) + b * t
                }
                let (p0, p1, p2, p3) = (pick(k - 1), pick(k), pick(k + 1), pick(k + 2))
                // 三次插值，经过每一档的颜色，光束中间最纯
                let q1 = (p2 - p0) * 0.5, q2 = p0 - p1 * 2.5 + p2 * 2 - p3 * 0.5, q3 = (p3 - p0) * 0.5 + (p1 - p2) * 1.5
                var c = p1 + (q1 + (q2 + q3 * f) * f) * f
                let threads = noise(turn * 90, 90, 1) * 0.05 + noise(turn * 700, 700, 2) * 0.03 + noise(turn * 2600, 2600, 3) * 0.035
                let grooves = noise(r * 60, 0, 4) * 0.05 + noise(r * 420, 0, 5) * 0.07
                c *= (1 + threads + grooves) * (1.06 - 0.12 * r)
                let at = (y * side + x) * 4
                for n in 0..<3 { pixels[at + n] = encode[Int((min(1, max(0, c[n])) * 4096).rounded())] }
            }
        }
        return CGDataProvider(data: Data(pixels) as CFData).flatMap {
            CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: Painter.colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// 应用里那张碟的压盘，照原来的数值放大。`zoom` 是一点放大多少倍，原来压盘半径 44
    private func clamp(_ p: Painter, at c: CGPoint, zoom: CGFloat) {
        let cg = p.context
        cg.saveGState(); defer { cg.restoreGState() }
        cg.translateBy(x: c.x, y: c.y); cg.scaleBy(x: zoom, y: zoom)
        // 没印的镜面圈和外面一道透明台阶
        let mirror = CGMutablePath(); mirror.addPath(Painter.circle(.zero, 54)); mirror.addPath(Painter.circle(.zero, 43.5))
        p.fill(mirror, .conic(from: -50, [
            (0, Ink(0xFFFFFF)), (0.1, Ink(0xC4C7CD)), (0.24, Ink(0x7C8089)), (0.4, Ink(0xB9BCC4)), (0.5, Ink(0xF4F5F7)), (0.62, Ink(0xA3A6AE)),
            (0.76, Ink(0x74777F)), (0.9, Ink(0xC2C5CB)), (1, Ink(0xFFFFFF)),
        ]), CGRect(x: -54, y: -54, width: 108, height: 108))
        p.ring(.zero, 54, width: 0.7, [(0, .white(0.9)), (0.5, .white(0.25)), (1, .black(0.45))])
        cg.translateBy(x: -Self.discCenter.x, y: -Self.discCenter.y)
        p.box(CGRect(x: 98, y: 98, width: 88, height: 88), radius: 44,
            fills: [.radial(Self.discCenter, radius: 44, [(0, Ink(0x1C1B1C)), (0.7, Ink(0x161516)), (1, Ink(0x111111))])], shadows: [.outer(0, 0, 0, 0.5, .black())])
        for degrees in [90.0, 210, 330] {
            let a = degrees * .pi / 180, stud = CGPoint(x: Self.discCenter.x + 14.1 * cos(a), y: Self.discCenter.y + 14.1 * sin(a)), shape = Painter.circle(stud, 2.55)
            p.fill(shape, .radial(CGPoint(x: stud.x - 0.61, y: stud.y - 0.82), radius: 3.6, [(0, Ink(0xF4F2F0)), (0.22, Ink(0x9A9897)), (0.6, Ink(0x2A2929)), (1, Ink(0x111111))]), shape.boundingBox)
            p.ring(stud, 2.55, width: 0.44, [(0, .black())])
        }
        cg.translateBy(x: Self.discCenter.x, y: Self.discCenter.y)
        p.ring(.zero, 43.6, width: 0.5, [(0, .white(0.3)), (0.5, .white(0.06)), (1, .white(0.12))])
        var separate = p; separate.isPremultiplied = false
        for radius in [34.0, 23] {
            separate.ring(.zero, radius, width: 0.7, [(0, .white(0.22)), (0.5, .white(0.04)), (1, .black(0.7))])
            p.ring(.zero, radius - 0.6, width: 0.5, [(0, .black(0.6))])
        }
        let spindle = Painter.circle(.zero, 4.2)
        p.fill(spindle, .radial(CGPoint(x: -0.84, y: -1.18), radius: 5.9, [(0, Ink(0xBDBBB9)), (0.3, Ink(0x4A4948)), (1, Ink(0x121212))]), spindle.boundingBox)
        p.ring(.zero, 4.2, width: 0.6, [(0, .black())])
        p.fill(Painter.circle(.zero, 1.2), .color(Ink(0x0A0A0A)), CGRect(x: -2, y: -2, width: 4, height: 4))
    }

    /// 给出 `tube` 时，碟面上嵌一扇数码管窗；16 和 32 点放不下字，不给
    func icon(tube: CGImage?) -> CGImage? {
        let whole = CGRect(x: 0, y: 0, width: 824, height: 824), center = CGPoint(x: 0.68, y: 0.70)
        guard let light = rainbow(side: Int(824 * scale), center: center) else { return nil }
        return Painter.image(whole, scale: scale) { p in
            p.drawUpright(light, in: whole)
            clamp(p, at: CGPoint(x: center.x * 824, y: center.y * 824), zoom: 2.3)
            if let tube {
                let window = CGRect(x: 112, y: 150, width: 600, height: 180)
                // 碟面上铣出的浅槽：上沿和左沿背光，下沿和右沿受光，窗嵌在里面
                p.box(window.insetBy(dx: -9, dy: -9), radius: 17, fills: [.linear(155, [(0, .black(0.5)), (0.5, .black(0.3)), (1, .black(0.12))])], shadows: [
                    .inner(1, 2.5, 3, 0, .black(0.5)), .outer(0.6, 1.8, 0.6, 0, .white(0.75)),
                ])
                p.box(window, radius: 9, fills: [.color(.black())], shadows: [.outer(0, 0, 0, 1.5, Ink(0x0A0A0B))])
                p.clipped(to: Painter.shape(window, radius: 9)) { p.context.interpolationQuality = .high; p.drawUpright(tube, in: window) }
                p.box(window, radius: 9, shadows: [.inner(0, 6, 10, 0, .black(0.85))])
            }
        }
    }
}
