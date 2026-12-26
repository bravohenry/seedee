// 画应用图标和 DMG 窗口的背景。由 scripts/art.sh 编译运行，参数是输出目录。
import LyricsOverlay
import SwiftUI

func save(_ image: CGImage, points: CGSize? = nil, _ path: String) {
    let picture = NSBitmapImageRep(cgImage: image)
    if let points { picture.size = points }
    try! picture.representation(using: .png, properties: [:])!.write(to: URL(filePath: path))
}

/// 裁成 macOS 图标的外形：1024 的画布，图标占 824，圆角 185.4，曲率连续，带一层淡影。
func masked(_ art: CGImage) -> CGImage {
    let context = CGContext(
        data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: Painter.colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let rect = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.interpolationQuality = .high
    let shape = Path(roundedRect: rect, cornerRadius: 185.4, style: .continuous).cgPath
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 20, color: CGColor(gray: 0, alpha: 0.3))
    context.addPath(shape)
    context.setFillColor(CGColor(gray: 0.5, alpha: 1))
    context.fillPath()
    context.restoreGState()
    context.addPath(shape)
    context.clip()
    context.draw(art, in: rect)
    return context.makeImage()!
}

/// 每次最多缩一半。一步缩到 16 像素，中间的像素会被跳过，图就花了。
func shrunk(_ image: CGImage, side: Int) -> CGImage {
    guard image.width > side else { return image }
    let next = max(side, image.width / 2)
    let context = CGContext(
        data: nil, width: next, height: next, bitsPerComponent: 8, bytesPerRow: 0, space: Painter.colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: next, height: next))
    return shrunk(context.makeImage()!, side: side)
}

MainActor.assumeIsolated {
    let out = CommandLine.arguments[1]
    _ = NSApplication.shared
    for font in ["Geist-Regular.ttf", "Chinese.ttf"] {
        CTFontManagerRegisterFontsForURL(Bundle.main.resourceURL!.appending(path: "Fonts/\(font)") as CFURL, .process, nil)
    }

    let icon = PanelArt(scale: 2, isDark: false)
    let lettered = masked(icon.icon(tube: PanelTube.image(width: 80, scale: 16, parts: [.init(text: "SEEdEE", right: 72.3)]))!)
    let plain = masked(icon.icon(tube: nil)!)
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            save(shrunk(points > 32 ? lettered : plain, side: points * scale), "\(out)/Seedee.iconset/icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png")
        }
    }

    for scale in [1, 2] as [CGFloat] {
        let tube = PanelTube.image(width: 80, scale: 1.5 * scale, parts: [.init(text: "SEEdEE", right: 74.5)])
        save(PanelArt(scale: scale, isDark: false).dmgFace(tube: tube)!, points: PanelArt.dmgSize, "\(out)/dmg@\(Int(scale))x.png")
    }
}
