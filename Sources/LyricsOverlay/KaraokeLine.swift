import AppKit
import CoreText
import LyricsCore

/// 一句歌词：底字，加一层从左往右逐渐露出的"已唱"颜色。
/// 露出的过程一次性排成 Core Animation 关键帧，由系统渲染进程执行，本应用不逐帧工作。
@MainActor
final class KaraokeLine {
    struct Style {
        var font: NSFont
        var color: NSColor
        var sungColor: NSColor
        var glowColor: NSColor
        var glowRadius: CGFloat = 3
        /// 一开始就有光晕。之后可以用 `setGlow` 改。
        var hasGlow = true
        /// 唱过的字自己的光晕，没唱的没有。
        var sungGlow: (color: NSColor, radius: CGFloat)?
        /// 字底下一圈柔和的深色影子。底板透得出背后的内容，字在浅色和花的地方也要看得清。
        var shadow: (opacity: CGFloat, radius: CGFloat)?
        /// 没有底板时给字描深色的边。
        var isOutlined = false
        /// 整个版面之后会转 90 度，这里只需要让汉字和假名反向立起来。
        var isVertical = false
        /// 靠左排，放不下就一直往下折。平时居中，最多两行，再长就缩小字号。
        var isLeading = false
        /// 同一个汉字中日文字形不同，回退字体要知道是哪种语言。
        var isJapanese: Bool
        var showsFurigana: Bool
    }

    private struct Row {
        var base: CALayer
        var drawBase: (_ hasGlow: Bool) -> CGImage?
        /// 裁剪层，宽度就是已唱的进度。
        var clip: CALayer
        var sung: CALayer
        /// 多数句子还没唱到就换歌了，唱到才画。
        var drawSung: () -> CGImage?
        /// 唱过的字的光晕。它有自己的遮罩，边缘是渐变的，否则光会在唱到的地方齐刷刷断掉。
        var halo: (layer: CALayer, mask: CALayer, draw: () -> CGImage?)?
        /// 唱到某个时间点时，裁剪层应有的宽度。空表示没有逐字时间。
        var stops: [(time: TimeInterval, value: CGFloat)]
    }

    /// 锚点在顶边中央，靠左排时在左上角。
    let layer = CALayer()
    let size: CGSize
    /// 最宽一行文字的宽度。
    let textWidth: CGFloat
    private var rows: [Row] = []
    /// 每个字占的地方，`layer` 坐标。没有逐字时间时整行算一个字。
    private var words: [(start: TimeInterval, frame: CGRect, textWidth: CGFloat)] = []
    /// 第一行唱到各个时刻的横坐标，从字的左边算起。空表示没有逐字时间。
    var path: [(time: TimeInterval, x: CGFloat)] { rows[0].stops.map { ($0.time, $0.value - Self.bleed) } }

    /// 给光晕、斜体和带附加符号的字留的边，避免字形被裁掉。
    static let bleed: CGFloat = 14

    init(_ line: LyricLine, style: Style, maxWidth: CGFloat, scale: CGFloat) {
        var font = style.font
        var ranges = Self.wrap(Self.attributed(line.text, font: font, color: style.color, style: style), maxWidth: maxWidth)
        while !style.isLeading, ranges.count > 2, font.pointSize > 12 {
            font = NSFont(descriptor: font.fontDescriptor, size: font.pointSize * 0.9) ?? font
            ranges = Self.wrap(Self.attributed(line.text, font: font, color: style.color, style: style), maxWidth: maxWidth)
        }

        let base = Self.attributed(line.text, font: font, color: style.color, style: style)
        let sung = Self.attributed(line.text, font: font, color: style.sungColor, style: style)
        let outline = NSMutableAttributedString(attributedString: base)
        // 线宽是字号的百分比。描边的颜色只能写在文字上，画的时候 Core Text 不看画布的颜色。
        outline.addAttributes([
            NSAttributedString.Key(kCTStrokeWidthAttributeName as String): 13,
            NSAttributedString.Key(kCTStrokeColorAttributeName as String): CGColor(srgbRed: 10 / 255, green: 12 / 255, blue: 14 / 255, alpha: 0.62),
        ], range: NSRange(location: 0, length: outline.length))
        let stops = Self.stops(for: line.words, rowStarts: ranges.map(\.location))
        let typeset = ranges.map { range in
            (range: range,
             base: CTLineCreateWithAttributedString(base.attributedSubstring(from: range)),
             sung: CTLineCreateWithAttributedString(sung.attributedSubstring(from: range)),
             outline: style.isOutlined ? CTLineCreateWithAttributedString(outline.attributedSubstring(from: range)) : nil)
        }

        // 行高取实际用到的字体，中文回退字体比西文字体高。不算字体自带的行距：
        // 日文字体的行距有半个字高，会让日文行上方空出一截。
        var (ascent, descent, textWidth): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        for row in typeset {
            var (a, d): (CGFloat, CGFloat) = (0, 0)
            let width = CTLineGetTypographicBounds(row.base, &a, &d, nil) - CTLineGetTrailingWhitespaceWidth(row.base)
            (ascent, descent) = (max(ascent, a), max(descent, d))
            textWidth = max(textWidth, CGFloat(width))
        }
        if style.isVertical {
            // 竖排的基线在字的正中。含西文或空格时字体报的高度会翻倍，列宽只按字号算。
            descent = font.pointSize * 0.55
            ascent = descent + (style.isJapanese && style.showsFurigana ? font.pointSize * 0.5 : 0)
        }
        descent = ceil(descent)
        let rowHeight = ceil(ascent) + descent
        self.textWidth = textWidth
        size = CGSize(width: style.isLeading ? ceil(textWidth) : maxWidth, height: rowHeight * CGFloat(ranges.count))
        layer.bounds = CGRect(origin: .zero, size: size)
        layer.anchorPoint = CGPoint(x: style.isLeading ? 0 : 0.5, y: 1)

        for (index, row) in typeset.enumerated() {
            let width = CGFloat(CTLineGetTypographicBounds(row.base, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(row.base))
            let frame = CGRect(
                x: (style.isLeading ? 0 : ((maxWidth - width) / 2).rounded()) - Self.bleed,
                y: rowHeight * CGFloat(ranges.count - 1 - index) - Self.bleed,
                width: ceil(width) + Self.bleed * 2, height: rowHeight + Self.bleed * 2)
            let origin = CGPoint(x: Self.bleed, y: Self.bleed + descent)

            let baseLayer = CALayer()
            baseLayer.frame = frame
            baseLayer.contentsScale = scale
            let outline = row.outline.map { (line: $0, fontSize: font.pointSize) }
            let drawBase = { (hasGlow: Bool) in
                Self.draw(
                    row.base, at: origin, size: frame.size, scale: scale,
                    glow: hasGlow ? (style.glowColor, style.glowRadius) : nil, shadow: style.shadow, outline: outline)
            }
            baseLayer.contents = drawBase(style.hasGlow)
            layer.addSublayer(baseLayer)

            let sungLayer = CALayer()
            sungLayer.frame = CGRect(origin: .zero, size: frame.size)
            sungLayer.contentsScale = scale
            var halo: (layer: CALayer, mask: CALayer, draw: () -> CGImage?)?
            if let glow = style.sungGlow {
                let (haloLayer, mask) = (CALayer(), CAGradientLayer())
                haloLayer.frame = frame
                haloLayer.contentsScale = scale
                mask.anchorPoint = CGPoint(x: 1, y: 0)
                mask.bounds = CGRect(x: 0, y: 0, width: frame.width + Self.bleed, height: frame.height)
                (mask.startPoint, mask.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
                mask.colors = [CGColor.black, CGColor.black, CGColor.clear]
                mask.locations = [0, NSNumber(value: 1 - Self.bleed / mask.bounds.width), 1]
                haloLayer.mask = mask
                layer.addSublayer(haloLayer)
                halo = (haloLayer, mask, { Self.draw(row.sung, at: origin, size: frame.size, scale: scale, glow: glow) })
            }
            let clip = CALayer()
            clip.anchorPoint = .zero
            clip.position = frame.origin
            clip.bounds = CGRect(x: 0, y: 0, width: 0, height: frame.height)
            clip.masksToBounds = true
            clip.addSublayer(sungLayer)
            layer.addSublayer(clip)

            let range = row.range
            let rowStops = stops.compactMap { stop -> (TimeInterval, CGFloat)? in
                guard stop.index >= range.location, stop.index <= range.location + range.length else { return nil }
                return (stop.time, Self.bleed + CTLineGetOffsetForStringIndex(row.sung, stop.index - range.location, nil))
            }
            // 从右往左的文字坐标递减，从左边露出是错的，不如不做逐字。
            let isLeftToRight = zip(rowStops, rowStops.dropFirst()).allSatisfy { $0.1 <= $1.1 }
            rows.append(Row(
                base: baseLayer, drawBase: drawBase, clip: clip, sung: sungLayer,
                drawSung: { Self.draw(row.sung, at: origin, size: frame.size, scale: scale, glow: nil) }, halo: halo, stops: isLeftToRight ? rowStops : []))

            let box = frame.insetBy(dx: Self.bleed, dy: Self.bleed)
            guard !line.words.isEmpty else {
                words.append((line.start, box, box.width))
                continue
            }
            var index = 0
            for word in line.words {
                let (start, end) = (max(index, range.location), min(index + word.text.utf16.count, range.location + range.length))
                index += word.text.utf16.count
                guard start < end else { continue }
                let trailing = word.text.reversed().prefix { $0.isWhitespace }.reduce(0) { $0 + String($1).utf16.count }
                func x(_ index: Int) -> CGFloat { CTLineGetOffsetForStringIndex(row.base, index - range.location, nil) }
                let (left, right) = (min(x(start), x(end)), max(x(start), x(end)))
                words.append((
                    word.start, CGRect(x: box.minX + left, y: box.minY, width: right - left, height: box.height),
                    x(max(start, min(end, index - trailing))) - x(start)))
            }
        }
    }

    /// 这一点上的字，`layer` 坐标。
    func word(at point: CGPoint) -> LyricsTarget? {
        words.first { $0.frame.contains(point) }.map {
            LyricsTarget(
                start: $0.start, layer: layer,
                underline: CGRect(x: $0.frame.minX + 1, y: $0.frame.minY, width: max(2, abs($0.textWidth) - 2), height: 1.5))
        }
    }

    /// 换成有光晕或没有光晕的样子。
    func setGlow(_ hasGlow: Bool, isAnimated: Bool) {
        for row in rows {
            let old = row.base.contents
            row.base.contents = row.drawBase(hasGlow)
            guard isAnimated, let old else { continue }
            let fade = CABasicAnimation(keyPath: "contents")
            fade.fromValue = old
            fade.duration = 0.3
            row.base.add(fade, forKey: "contents")
        }
    }

    /// 还没唱到。
    func reset() {
        for row in rows {
            row.clip.removeAllAnimations()
            row.clip.bounds.size.width = 0
            row.halo?.mask.removeAllAnimations()
            row.halo?.mask.position.x = 0
        }
    }

    /// 按时钟播放逐字动画。没有逐字时间的句子保持原色。
    func play(_ clock: PlaybackClock, now: TimeInterval) {
        for row in rows {
            if !row.stops.isEmpty, row.sung.contents == nil { row.sung.contents = row.drawSung() }
            row.clip.follow(clock, "bounds.size.width", row.stops, now: now)
            guard let halo = row.halo, !row.stops.isEmpty else { continue }
            if halo.layer.contents == nil { halo.layer.contents = halo.draw() }
            halo.mask.follow(clock, "position.x", row.stops, now: now)
        }
    }

    /// 每个词的起点和终点对应的 UTF-16 下标。时间保证不倒退。
    /// 一个词跨了折行时，在折行处补一个按长度估算的时间点。
    private static func stops(for words: [LyricWord], rowStarts: [Int]) -> [(time: TimeInterval, index: Int)] {
        var stops: [(time: TimeInterval, index: Int)] = []
        func add(_ time: TimeInterval, _ index: Int) {
            if let last = stops.last {
                for start in rowStarts where start > last.index && start < index {
                    let fraction = Double(start - last.index) / Double(index - last.index)
                    stops.append((last.time + (time - last.time) * fraction, start))
                }
            }
            stops.append((time, index))
        }
        var index = 0
        var time = -TimeInterval.infinity
        for (position, word) in words.enumerated() {
            let nextStart = position + 1 < words.count ? words[position + 1].start : .infinity
            time = max(time, word.start)
            add(time, index)
            index += word.text.utf16.count
            time = max(time, min(word.end, nextStart))
            add(time, index)
        }
        return stops
    }

    /// 放不下时折成长度接近的几行，而不是第一行满、第二行剩一两个字。
    private static func wrap(_ string: NSAttributedString, maxWidth: CGFloat) -> [NSRange] {
        let width = CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(string), nil, nil, nil))
        let count = max(1, Int(ceil(width / maxWidth)))
        guard count > 1 else { return [NSRange(location: 0, length: string.length)] }

        func breaks(at limit: CGFloat) -> [NSRange] {
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            var ranges: [NSRange] = []
            var start = 0
            while start < string.length {
                let length = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(limit)))
                ranges.append(NSRange(location: start, length: length))
                start += length
            }
            return ranges
        }
        let balanced = breaks(at: min(maxWidth, width / CGFloat(count) * 1.12))
        return balanced.count == count ? balanced : breaks(at: maxWidth)
    }

    /// 竖排时横躺的文字：韩文以前的各种拼音文字，连同词间的空格和撇号。
    private static let sideways = /[!-\u{10FF}\u{1E00}-\u{1FFF}]+(?:[\s\u{2019}]+[!-\u{10FF}\u{1E00}-\u{1FFF}]+)*/.matchingSemantics(.unicodeScalar)

    private static func attributed(_ text: String, font: NSFont, color: NSColor, style: Style) -> NSAttributedString {
        let string = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let all = NSRange(location: 0, length: string.length)
        if style.isJapanese { string.addAttribute(NSAttributedString.Key(kCTLanguageAttributeName as String), value: "ja", range: all) }
        if style.isVertical {
            string.addAttribute(NSAttributedString.Key(kCTVerticalFormsAttributeName as String), value: true, range: all)
            // 西文和数字随版面一起转 90 度，逐个正立会拆散单词。正立字的基线在字的正中，西文要下移半个字高才对齐。
            for match in text.matches(of: sideways) {
                let range = NSRange(match.range, in: text)
                string.removeAttribute(NSAttributedString.Key(kCTVerticalFormsAttributeName as String), range: range)
                string.addAttribute(NSAttributedString.Key(kCTBaselineOffsetAttributeName as String), value: -font.capHeight / 2, range: range)
            }
        }
        if style.isJapanese, style.showsFurigana {
            for (range, reading) in Furigana.annotations(for: text) {
                let ruby = CTRubyAnnotationCreateWithAttributes(
                    .auto, .auto, .before, reading as CFString, [kCTRubyAnnotationSizeFactorAttributeName: 0.5] as CFDictionary)
                string.addAttribute(NSAttributedString.Key(kCTRubyAnnotationAttributeName as String), value: ruby, range: range)
            }
        }
        return string
    }

    private static func draw(_ line: CTLine, at origin: CGPoint, size: CGSize, scale: CGFloat, glow: (color: NSColor, radius: CGFloat)?,
        shadow: (opacity: CGFloat, radius: CGFloat)? = nil, outline: (line: CTLine, fontSize: CGFloat)? = nil
    ) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: Int(ceil(size.width * scale)), height: Int(ceil(size.height * scale)),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        if let outline {
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: 0, height: -outline.fontSize * 0.04 * scale), blur: outline.fontSize * 0.28 * scale,
                color: CGColor(gray: 0, alpha: 0.5))
            context.setLineJoin(.round)
            context.textPosition = origin
            CTLineDraw(outline.line, context)
            context.restoreGState()
        }
        if let shadow {
            // 字画在画布外面，只留影子，字的边缘才不会叠粗。
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: size.width * 2 * scale, height: 0), blur: shadow.radius * 2 * scale, color: CGColor(gray: 0, alpha: shadow.opacity))
            context.textPosition = CGPoint(x: origin.x - size.width * 2, y: origin.y)
            CTLineDraw(line, context)
            context.restoreGState()
        }
        if let glow {
            // CGContext 的 blur 约为 CALayer.shadowRadius 的两倍，而且不受画布缩放影响，要自己乘。
            context.setShadow(offset: .zero, blur: glow.radius * 2 * scale, color: glow.color.cgColor)
        }
        context.textPosition = origin
        CTLineDraw(line, context)
        return context.makeImage()
    }
}
