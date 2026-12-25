import CoreGraphics
import Foundation
import LyricsOverlay

/// 从封面里取颜色给歌词用。只取色相和鲜艳程度，亮度固定，放在深色底板上才总是看得清。
enum CoverColor {
    /// 封面基本是黑白灰时返回空。
    static func accent(of cover: CGImage) -> LyricsAccent? {
        let side = 48
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cover, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { return nil }

        // 按色相分成 36 份，越鲜艳的像素越算数，小面积的亮色才压得过大片灰底。
        let count = 36
        var bins = [(weight: Double, pixels: Int, a: Double, b: Double)](repeating: (0, 0, 0, 0), count: count)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let color = Oklab(red: Double(pixels[index]) / 255, green: Double(pixels[index + 1]) / 255, blue: Double(pixels[index + 2]) / 255)
            guard color.chroma > 0.04, color.lightness > 0.2 else { continue }
            let turn = (color.hue / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
            let bin = min(count - 1, Int(turn * Double(count)))
            bins[bin].weight += color.chroma
            bins[bin].pixels += 1
            bins[bin].a += color.a
            bins[bin].b += color.b
        }
        // 相邻的色相算一种颜色。
        func around(_ bin: Int) -> [Int] { [(bin + count - 1) % count, bin, (bin + 1) % count] }
        func weight(_ bin: Int) -> Double { around(bin).reduce(0) { $0 + bins[$1].weight } }
        let best = around((0..<count).max { weight($0) < weight($1) }!)
        let size = best.reduce(0) { $0 + bins[$1].pixels }
        guard size * 50 > side * side else { return nil }

        let (a, b) = (best.reduce(0) { $0 + bins[$1].a } / Double(size), best.reduce(0) { $0 + bins[$1].b } / Double(size))
        let (hue, chroma) = (atan2(b, a), hypot(a, b))
        // 每种色相在不同亮度下能到的鲜艳程度不同：黄要亮，红要暗。在给定的亮度里挑最鲜艳的，一样鲜艳就取亮的。
        func color(_ lightnesses: ClosedRange<Double>, chroma wanted: Double, hue: Double) -> StyleColor {
            var best = (chroma: -1.0, color: StyleColor(red: 1, green: 1, blue: 1))
            for lightness in stride(from: lightnesses.upperBound, through: lightnesses.lowerBound, by: -0.02) {
                for chroma in stride(from: wanted, to: best.chroma, by: -0.005) {
                    guard let color = Oklab(lightness: lightness, a: chroma * cos(hue), b: chroma * sin(hue)).srgb else { continue }
                    best = (chroma, color)
                    break
                }
            }
            return best.color
        }
        // 底板染成同一个色相，字再亮也容易糊在一起，所以往旁边更亮的色相挪：红、粉变橙，蓝、紫变青。
        // 黄到青之间本来就又亮又艳，不挪。暖色按远近挪，红不会变成黄。
        let turn = (hue * 180 / .pi + 397.5).truncatingRemainder(dividingBy: 360) - 37.5
        let moved = turn < 85 ? turn + min(55, (85 - turn) * 0.7) : turn > 200 ? max(200, turn - 55) : turn
        let plate = color(0.42...0.56, chroma: min(max(chroma * 2, 0.16), 0.26), hue: hue)
        return LyricsAccent(
            sung: color(0.82...0.9, chroma: 0.2, hue: moved * .pi / 180),
            glow: color(0.3...0.4, chroma: 0.2, hue: hue),
            tickerSung: color(0.76...0.88, chroma: min(max(chroma * 1.3, 0.12), 0.2), hue: hue),
            tickerGlow: color(0.66...0.84, chroma: min(max(chroma * 1.6, 0.16), 0.28), hue: hue),
            // 再往黑里压四分之一。
            plate: StyleColor(red: plate.red * 0.75, green: plate.green * 0.75, blue: plate.blue * 0.75))
    }
}

/// 明暗和眼睛看到的一致的颜色空间。
private struct Oklab {
    var lightness, a, b: Double
    var chroma: Double { hypot(a, b) }
    var hue: Double { atan2(b, a) }

    init(lightness: Double, a: Double, b: Double) { (self.lightness, self.a, self.b) = (lightness, a, b) }

    init(red: Double, green: Double, blue: Double) {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        let (r, g, b) = (linear(red), linear(green), linear(blue))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        self.init(
            lightness: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// 超出 sRGB 时为空。
    var srgb: StyleColor? {
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        let channels = [
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
        ]
        guard channels.allSatisfy({ (-0.0005...1.0005).contains($0) }) else { return nil }
        let encoded = channels.map { value in
            let value = min(max(value, 0), 1)
            return value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
        }
        return StyleColor(red: encoded[0], green: encoded[1], blue: encoded[2])
    }
}
