import CoreGraphics

/// 数码管的字形，画在 10 × 16 的格子里。
package enum SevenSegment {
    package static let strokes: [Character: String] = [
        "a": "M2 0H8L6.7 1.8H3.3Z", "b": "M8.5 .4V7.2L7.6 8 6.9 7.2V2.2Z", "c": "M8.5 15.6V8.8L7.6 8 6.9 8.8V13.8Z",
        "d": "M2 16H8L6.7 14.2H3.3Z", "e": "M1.5 15.6V8.8L2.4 8 3.1 8.8V13.8Z", "f": "M1.5 .4V7.2L2.4 8 3.1 7.2V2.2Z",
        "g": "M2.9 8L3.7 7.1H6.3L7.1 8 6.3 8.9H3.7Z",
    ]
    package static let digits: [Character: String] = [
        "0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd", "6": "afgedc", "7": "abc",
        "8": "abcdefg", "9": "abcdfg", "-": "g", "S": "afgcd", "E": "afged", "d": "bcdeg",
    ]
    /// 不是七段拼成的字，没亮时也只有自己。
    package static let marks: [Character: String] = [
        ":": "M1 4.5h1.9v1.9H1zM1 10h1.9v1.9H1z", ".": "M.6 14.2h1.8V16H.6z", "+": "M1.8 7.2h6.4v1.6H1.8zM4.2 4.8h1.6v6.4H4.2z",
    ]

    /// 读数每秒重画一次，解析笔画比画它还贵，所以只解析一次。
    @MainActor private static let strokePaths = strokes.mapValues(svgPath), markPaths = marks.mapValues(svgPath)

    package static func advance(_ character: Character) -> CGFloat { character == ":" || character == "." ? 4 : 10.5 }

    /// 白色的读数，斜 6 度。没亮的笔画隐约可见。四周留 `bleed` 放光晕。
    package static let bleed: CGFloat = 4
    package static let height: CGFloat = 18
    private static let zoom: CGFloat = 1.125

    package static func width(of text: String) -> CGFloat { text.reduce(0) { $0 + advance($1) } * zoom }

    @MainActor package static func whiteImage(_ text: String, scale: CGFloat) -> CGImage? {
        let ink = Ink(0xEAF3FF)
        let area = CGRect(x: -bleed, y: -bleed, width: width(of: text) + bleed * 2, height: height + bleed * 2)
        return Painter.image(area, scale: scale) { painter in
            let context = painter.context
            context.scaleBy(x: zoom, y: zoom)
            context.concatenate(CGAffineTransform(a: 1, b: 0, c: -tan(6 * .pi / 180), d: 1, tx: 1.5, ty: 0))
            for character in text {
                let on = digits[character] ?? ""
                context.setFillColor(ink.faded(0.09).cg)
                if marks[character] == nil {
                    for (name, path) in strokePaths where !on.contains(name) { context.addPath(path) }
                    context.fillPath()
                }
                context.saveGState()
                context.setShadow(offset: .zero, blur: 3 * scale, color: ink.faded(0.7).cg)
                context.setFillColor(ink.cg)
                if let mark = markPaths[character] { context.addPath(mark) }
                for (name, path) in strokePaths where on.contains(name) { context.addPath(path) }
                context.fillPath()
                context.restoreGState()
                context.translateBy(x: advance(character), y: 0)
            }
        }
    }
}
