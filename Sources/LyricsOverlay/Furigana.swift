import AppKit
import CoreText

/// 给日文汉字标注读音。读音来自系统词典，多音字可能不准。
enum Furigana {
    static func annotations(for text: String) -> [(range: NSRange, reading: String)] {
        let string = text as NSString
        let tokenizer = CFStringTokenizerCreate(
            nil, string, CFRange(location: 0, length: string.length), kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale)
        var annotations: [(NSRange, String)] = []
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let range = NSRange(location: token.location, length: token.length)
            guard let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String,
                  let reading = latin.applyingTransform(.latinToHiragana, reverse: false),
                  let match = split(Array(string.substring(with: range)), Array(reading)) else { continue }
            let word = Array(string.substring(with: range))
            let start = String(word[..<match.lowerBound]).utf16.count
            let length = String(word[match]).utf16.count
            let kana = Array(reading)
            annotations.append((
                NSRange(location: range.location + start, length: length),
                String(kana[match.lowerBound..<kana.count - (word.count - match.upperBound)])))
        }
        return annotations
    }

    /// 去掉词首尾与读音相同的假名，只给剩下含汉字的部分注音："食べる" → "食"。
    static func split(_ word: [Character], _ reading: [Character]) -> Range<Int>? {
        guard word.contains(where: { $0.unicodeScalars.contains { $0.properties.isIdeographic } }) else { return nil }
        var start = 0
        while start < word.count, start < reading.count, word[start] == reading[start] { start += 1 }
        var tail = 0
        while word.count - tail > start, reading.count - tail > start,
              word[word.count - 1 - tail] == reading[reading.count - 1 - tail] { tail += 1 }
        return word.count - tail > start && reading.count - tail > start ? start..<word.count - tail : nil
    }
}
