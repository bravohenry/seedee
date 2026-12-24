import CoreGraphics
import Foundation
import LyricsOverlay

/// 红色数码管。亮度全部在线性空间里相加，最后才转成 sRGB。
/// 光从笔画出来，在导光体、环氧表面和茶色罩板里各散开一点，散得越远越淡，到窗沿就断。
@MainActor
enum PanelTube {
    struct Part: Hashable {
        var text: String
        /// 右边缘的横坐标。
        var right: CGFloat
        var isLit = true
    }

    static let height: CGFloat = 24

    private static let lit: [Float] = [0.86, 0.0035, 0.002]
    private static let hot: [Float] = [0.2, 0.009, 0.004]
    private static let floor: [Float] = [0.0033, 0.0027, 0.0027]
    private static let body: [Float] = [0.0016, 0.0009, 0.0009]
    /// 高斯的标准差（点）和占笔画发光的比例。
    private static let spread: [(deviation: CGFloat, share: Float)] = [(0.4, 0.09), (1.2, 0.03), (4, 0.006), (10, 0.007)]
    /// 没点亮的笔画比周围的黑底多散回这么多光。
    private static let leak: Float = 0.25

    /// 字形画在 10 × 16 的格子里，放大到字高 17 点。
    private static let zoom: CGFloat = 17 / 16
    private static let slant = tan(10 * CGFloat.pi / 180)
    /// 光晕要占的边。
    private static let bleed: CGFloat = 22

    private static let cuts = "M8.35 0L6.7 2.1M1.65 0L3.3 2.1M8.35 16L6.7 13.9M1.65 16L3.3 13.9M7.2 8H9M1.2 8H2.8"

    private static let encoded: [UInt8] = (0...4096).map {
        let value = Double($0) / 4096
        return UInt8((255 * (value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055)).rounded())
    }

    private struct Glyph { var width: Int; var lit, hot, dark, halo: [Float] }
    private struct GlyphKey: Hashable { var character: Character; var isLit: Bool; var scale: CGFloat }
    /// 每个字形只算一次。光可以直接相加，换数字时把存好的图加起来就行。
    private static var glyphs: [GlyphKey: Glyph] = [:]

    private static func advance(_ character: Character) -> CGFloat { SevenSegment.advance(character) * zoom }

    static func image(width: CGFloat, scale: CGFloat, parts: [Part]) -> CGImage? {
        let (columns, rows) = (Int((width * scale).rounded()), Int((height * scale).rounded()))
        let count = columns * rows
        var (lit, hot, dark, halo) = (
            [Float](repeating: 0, count: count), [Float](repeating: 0, count: count),
            [Float](repeating: 0, count: count), [Float](repeating: 0, count: count))
        for part in parts {
            var x = part.right - part.text.reduce(0) { $0 + advance($1) }
            for character in part.text {
                let glyph = glyph(GlyphKey(character: character, isLit: part.isLit, scale: scale), rows: rows)
                let left = Int(((x - bleed) * scale).rounded())
                x += advance(character)
                for column in max(0, -left)..<max(max(0, -left), min(glyph.width, columns - left)) {
                    for row in 0..<rows {
                        let (from, to) = (row * glyph.width + column, row * columns + left + column)
                        lit[to] += glyph.lit[from]
                        hot[to] += glyph.hot[from]
                        dark[to] += glyph.dark[from]
                        halo[to] += glyph.halo[from]
                    }
                }
            }
        }
        var pixels = [UInt8](repeating: 255, count: count * 4)
        for index in 0..<count {
            let light = lit[index] + halo[index] * (1 + leak * dark[index])
            for channel in 0..<3 {
                let value = floor[channel] + body[channel] * dark[index] + Self.lit[channel] * light + Self.hot[channel] * hot[index]
                pixels[index * 4 + channel] = encoded[min(4096, Int((4096 * value).rounded()))]
            }
        }
        return CGDataProvider(data: Data(pixels) as CFData).flatMap {
            CGImage(
                width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4, space: Painter.colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: $0, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent)
        }
    }

    private static func glyph(_ key: GlyphKey, rows: Int) -> Glyph {
        if let known = glyphs[key] { return known }
        let scale = key.scale
        let width = Int(((advance(key.character) + bleed * 2) * scale).rounded(.up))
        var lit: [Float], dark: [Float]
        if let mark = SevenSegment.marks[key.character] {
            lit = coverage(key.isLit ? mark : "", width, rows, scale)
            dark = coverage(key.isLit ? "" : mark, width, rows, scale)
        } else {
            let on = key.isLit ? SevenSegment.digits[key.character] ?? "" : ""
            lit = coverage(SevenSegment.strokes.filter { on.contains($0.key) }.values.joined(), width, rows, scale)
            dark = coverage(SevenSegment.strokes.filter { !on.contains($0.key) }.values.joined(), width, rows, scale)
        }
        // 导光体的边是软的。先变软再切缝，缝里才是真的黑。
        lit = blurred(lit, width, rows, 0.26 * scale)
        if SevenSegment.marks[key.character] == nil {
            for (index, cut) in coverage(cuts, width, rows, scale, line: 1.05).enumerated() {
                lit[index] *= 1 - cut
                dark[index] *= 1 - cut
            }
        }
        var halo = [Float](repeating: 0, count: lit.count)
        for (deviation, share) in spread {
            for (index, value) in blurred(lit, width, rows, deviation * scale).enumerated() { halo[index] += value * share }
        }
        // 管芯在笔画正中，两边和两头略暗。
        let hot = zip(lit, blurred(lit, width, rows, 0.9 * scale)).map { $0 * pow(min(1, $1 * 1.15), 3) }
        let glyph = Glyph(width: width, lit: lit, hot: hot, dark: dark, halo: halo)
        glyphs[key] = glyph
        return glyph
    }

    private static func coverage(_ path: String, _ width: Int, _ height: Int, _ scale: CGFloat, line: CGFloat? = nil) -> [Float] {
        var bytes = [UInt8](repeating: 0, count: width * height)
        guard !path.isEmpty else { return bytes.map(Float.init) }
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.concatenate(CGAffineTransform(
                a: scale, b: 0, c: -slant * scale, d: scale, tx: (bleed + 16 * zoom * slant) * scale, ty: 3.5 * scale))
            context.scaleBy(x: zoom, y: zoom)
            let path = svgPath(path)
            context.addPath(path)
            context.setStrokeColor(gray: line == nil ? 0 : 1, alpha: 1)
            if let line {
                context.setLineWidth(line)
            } else {
                context.setFillColor(gray: 1, alpha: 1)
                context.fillPath()
                // 每一笔四周收 0.15 点。
                context.setLineWidth(0.3 / zoom)
                context.addPath(path)
            }
            context.strokePath()
        }
        return bytes.map { Float($0) / 255 }
    }

    private static func blurred(_ source: [Float], _ width: Int, _ height: Int, _ deviation: CGFloat) -> [Float] {
        let radius = Int((deviation * 3).rounded(.up))
        var kernel = (0...radius).map { Float(exp(-Double($0 * $0) / Double(2 * deviation * deviation))) }
        let total = kernel[0] + 2 * kernel.dropFirst().reduce(0, +)
        kernel = kernel.map { $0 / total }
        func pass(_ source: [Float], length: Int, step: Int, count: Int, stride: Int) -> [Float] {
            var output = [Float](repeating: 0, count: source.count)
            for line in 0..<count {
                for index in 0..<length {
                    let value = source[line * stride + index * step]
                    guard value != 0 else { continue }
                    for target in max(0, index - radius)...min(length - 1, index + radius) {
                        output[line * stride + target * step] += value * kernel[abs(target - index)]
                    }
                }
            }
            return output
        }
        return pass(
            pass(source, length: width, step: 1, count: height, stride: width), length: height, step: width, count: width, stride: 1)
    }
}
