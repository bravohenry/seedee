import AppKit
import CoreText

/// sRGB 颜色。CSS 的 `color-mix` 按 sRGB 数值混合，这里照做。
package struct Ink {
    package var red, green, blue: CGFloat
    package var alpha: CGFloat = 1

    package init(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) {
        (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
    }

    package init(_ hex: UInt32, _ alpha: CGFloat = 1) {
        self.init(CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, alpha)
    }

    package static func white(_ alpha: CGFloat = 1) -> Ink { Ink(1, 1, 1, alpha) }
    package static func black(_ alpha: CGFloat = 1) -> Ink { Ink(0, 0, 0, alpha) }

    /// 自己占 `share`，其余是 `other`。
    package func mixed(_ share: CGFloat, with other: Ink) -> Ink {
        func blend(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a * share + b * (1 - share) }
        return Ink(blend(red, other.red), blend(green, other.green), blend(blue, other.blue), blend(alpha, other.alpha))
    }

    package func faded(_ alpha: CGFloat) -> Ink { Ink(red, green, blue, self.alpha * alpha) }

    package var cg: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

/// 按 CSS 的规则画渐变、颗粒和内外阴影。设计稿是用 CSS 写的，数值可以原样照抄。
/// 坐标原点在左上角，y 向下，单位是点。
package struct Painter {
    package enum Fill {
        case color(Ink)
        /// 角度同 CSS：0 度向上，顺时针。
        case linear(CGFloat, [(CGFloat, Ink)])
        case radial(CGPoint, radius: CGFloat, [(CGFloat, Ink)])
        case conic(from: CGFloat, [(CGFloat, Ink)])
        case tile(CGImage)
    }

    /// CSS 的 `box-shadow`。模糊值是高斯标准差的两倍。
    package struct Shadow {
        package var x, y, blur, spread: CGFloat
        package var ink: Ink
        package var isInner: Bool

        package static func outer(_ x: CGFloat, _ y: CGFloat, _ blur: CGFloat = 0, _ spread: CGFloat = 0, _ ink: Ink) -> Shadow {
            Shadow(x: x, y: y, blur: blur, spread: spread, ink: ink, isInner: false)
        }
        package static func inner(_ x: CGFloat, _ y: CGFloat, _ blur: CGFloat = 0, _ spread: CGFloat = 0, _ ink: Ink) -> Shadow {
            Shadow(x: x, y: y, blur: blur, spread: spread, ink: ink, isInner: true)
        }
    }

    package let context: CGContext
    package let scale: CGFloat
    /// 渐变里颜色和透明度一起混合，同 CSS。SVG 的渐变是分开混合的。
    package var isPremultiplied = true

    package static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    /// 画出 `area` 这一块，`area` 可以比物体大，好放下影子。
    package static func image(_ area: CGRect, scale: CGFloat, _ draw: (Painter) -> Void) -> CGImage? {
        // 减去的一点是浮点误差，否则正好整数时可能多出一个像素。
        let (width, height) = (Int((area.width * scale - 0.001).rounded(.up)), Int((area.height * scale - 0.001).rounded(.up)))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -area.minX, y: -area.minY)
        // 字按灰度抗锯齿，次像素渲染会让浅色字变粗。
        context.setShouldSmoothFonts(false)
        draw(Painter(context: context, scale: scale))
        return context.makeImage()
    }

    // MARK: 盒子

    /// `radius` 超过边长一半就是圆。
    package static func shape(_ rect: CGRect, radius: CGFloat) -> CGPath {
        guard rect.width > 0, rect.height > 0 else { return CGMutablePath() }
        let limit = min(rect.width, rect.height) / 2
        return CGPath(roundedRect: rect, cornerWidth: min(max(0, radius), limit), cornerHeight: min(max(0, radius), limit), transform: nil)
    }

    /// 填充从下到上排，阴影和 CSS 一样，先写的在上面。
    package func box(_ rect: CGRect, radius: CGFloat = 0, fills: [Fill] = [], shadows: [Shadow] = []) {
        let shape = Self.shape(rect, radius: radius)
        for shadow in shadows.reversed() where !shadow.isInner {
            context.saveGState()
            clip(outside: shape, around: rect)
            let grown = rect.insetBy(dx: -shadow.spread, dy: -shadow.spread).offsetBy(dx: shadow.x, dy: shadow.y)
            cast(Self.shape(grown, radius: radius > 0 ? radius + shadow.spread : 0), shadow)
            context.restoreGState()
        }
        // 底色和内阴影只裁一次。各裁各的话，边缘的半透明像素会越叠越实，圆角看着偏方。
        context.saveGState()
        context.addPath(shape)
        context.clip()
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        for fill in fills { self.fill(rect, fill) }
        for shadow in shadows.reversed() where shadow.isInner {
            context.saveGState()
            let hole = rect.insetBy(dx: shadow.spread, dy: shadow.spread).offsetBy(dx: shadow.x, dy: shadow.y)
            let ring = CGMutablePath()
            ring.addRect(rect.insetBy(dx: -100, dy: -100))
            ring.addPath(Self.shape(hole, radius: radius - shadow.spread))
            cast(ring, shadow)
            context.restoreGState()
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private func clip(outside shape: CGPath, around rect: CGRect) {
        context.addRect(rect.insetBy(dx: -300, dy: -300))
        context.addPath(shape)
        context.clip(using: .evenOdd)
    }

    /// 只留影子：把投影的形状挪到画布外很远，影子再挪回来。
    private func cast(_ path: CGPath, _ shadow: Shadow) {
        guard shadow.blur > 0 else {
            context.setFillColor(shadow.ink.cg)
            context.addPath(path)
            return context.fillPath(using: .evenOdd)
        }
        let far: CGFloat = 4000
        // 阴影的偏移和模糊不受坐标变换影响，要自己乘缩放。
        context.setShadow(offset: CGSize(width: far * scale, height: 0), blur: shadow.blur * scale, color: shadow.ink.cg)
        context.translateBy(x: -far, y: 0)
        context.setFillColor(.black)
        context.addPath(path)
        context.fillPath(using: .evenOdd)
    }

    package func fill(_ rect: CGRect, _ fill: Fill) {
        let options: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        switch fill {
        case .color(let ink):
            context.setFillColor(ink.cg)
            context.fill(rect)
        case .linear(let degrees, let stops):
            let angle = degrees * .pi / 180
            let half = (abs(rect.width * sin(angle)) + abs(rect.height * cos(angle))) / 2
            let (dx, dy) = (sin(angle) * half, -cos(angle) * half)
            context.drawLinearGradient(
                gradient(stops), start: CGPoint(x: rect.midX - dx, y: rect.midY - dy),
                end: CGPoint(x: rect.midX + dx, y: rect.midY + dy), options: options)
        case .radial(let center, let radius, let stops):
            context.drawRadialGradient(
                gradient(stops), startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: options)
        case .conic(let degrees, let stops):
            // CSS 从正上方开始，这里从正右方开始。
            CGContextDrawConicGradient(context, gradient(stops), CGPoint(x: rect.midX, y: rect.midY), (degrees - 90) * .pi / 180)
        case .tile(let image):
            context.interpolationQuality = .none
            let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
            // 画布是上下颠倒的，图片要再翻回来。
            context.saveGState()
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: CGPoint(x: 0, y: -size.height), size: size), byTiling: true)
            context.restoreGState()
        }
    }

    /// CSS 先乘透明度再混合，这里是分开混合。两端透明度不同时多取几个点，按 CSS 的算法补上。
    private func gradient(_ stops: [(CGFloat, Ink)]) -> CGGradient {
        var all = Array(stops.prefix(1))
        for (from, to) in zip(stops, stops.dropFirst()) {
            if isPremultiplied, from.1.alpha != to.1.alpha {
                for step in 0...8 {
                    let share = CGFloat(step) / 8
                    let alpha = from.1.alpha * (1 - share) + to.1.alpha * share
                    func blend(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
                        alpha == 0 ? 0 : (a * from.1.alpha * (1 - share) + b * to.1.alpha * share) / alpha
                    }
                    // 全透明的一端没有颜色，借用另一端的。
                    let ink = alpha == 0 ? (from.1.alpha == 0 ? to.1 : from.1).faded(0)
                        : Ink(blend(from.1.red, to.1.red), blend(from.1.green, to.1.green), blend(from.1.blue, to.1.blue), alpha)
                    all.append((from.0 + (to.0 - from.0) * share, ink))
                }
            } else {
                all.append(to)
            }
        }
        return CGGradient(colorsSpace: Self.colorSpace, colors: all.map(\.1.cg) as CFArray, locations: all.map(\.0))!
    }

    // MARK: 图形和字

    package func clipped(to path: CGPath, _ draw: () -> Void) {
        context.saveGState()
        context.addPath(path)
        context.clip(using: .evenOdd)
        draw()
        context.restoreGState()
    }

    package static func circle(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2), transform: nil)
    }

    /// 用 `fill` 填满 `path`。渐变按 `box` 的大小算。
    package func fill(_ path: CGPath, _ fill: Fill, _ box: CGRect) {
        clipped(to: path) { self.fill(box, fill) }
    }

    /// 画布是上下颠倒的，图片要再翻回来。
    package func drawUpright(_ image: CGImage, in rect: CGRect) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    /// 一圈线，颜色沿左上到右下渐变。
    package func ring(_ center: CGPoint, _ radius: CGFloat, width: CGFloat, _ stops: [(CGFloat, Ink)]) {
        let bounds = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        clipped(to: Self.circle(center, radius).copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 10)) {
            fill(bounds.insetBy(dx: -width, dy: -width), stops.count == 1 ? .color(stops[0].1) : .linear(135, stops))
        }
    }

    package func draw(_ line: CTLine, at baseline: CGPoint) {
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = baseline
        CTLineDraw(line, context)
    }
}

/// SVG 路径里用到的一小部分写法：M、L、H、V、Z 和它们的小写。
package func svgPath(_ text: String) -> CGPath {
    let path = CGMutablePath()
    let tokens = text.matches(of: /[A-Za-z]|-?(?:\d+\.?\d*|\.\d+)/).map { String($0.output) }
    var index = 0
    var command: Character = "M"
    var point = CGPoint.zero
    func number() -> CGFloat {
        defer { index += 1 }
        return CGFloat(Double(tokens[index])!)
    }
    while index < tokens.count {
        if let letter = tokens[index].first, letter.isLetter {
            command = letter
            index += 1
        }
        let origin = command.isLowercase ? point : .zero
        switch command {
        case "M", "m":
            point = CGPoint(x: origin.x + number(), y: origin.y + number())
            path.move(to: point)
            // 后面直接跟着的坐标算连线。
            command = command == "M" ? "L" : "l"
            continue
        case "L", "l": point = CGPoint(x: origin.x + number(), y: origin.y + number())
        case "H", "h": point.x = origin.x + number()
        case "V", "v": point.y = origin.y + number()
        default:
            path.closeSubpath()
            point = path.currentPoint
            continue
        }
        path.addLine(to: point)
    }
    return path
}
