import Foundation
import Testing
@testable import LyricsCore

@Test func 读LyricsX存下的LRCX() throws {
    let text = """
    [ti:x]
    [00:10.000]Hello world
    [00:10.000][tr:zh-Hans]你好世界
    [00:10.000][tt]<0,0><500,6><1200,11><2000>
    [00:20.000]夜空
    [00:20.000][tt]<0,0><400,1><900>
    """
    let lyrics = try #require(LyricsFormat.lrcx.parse(text))
    #expect(lyrics.lines.count == 2)
    #expect(lyrics.lines[0].text == "Hello world")
    #expect(lyrics.lines[0].translation == "你好世界")
    #expect(lyrics.lines[0].words.map(\.text) == ["Hello ", "world"])
    #expect(lyrics.lines[0].words.map(\.end) == [10.5, 11.2])
    // 最后一个标签之后还有字，用总时长收尾。
    #expect(lyrics.lines[1].words.map(\.text) == ["夜", "空"])
    #expect(lyrics.lines[1].words.map(\.end) == [20.4, 20.9])
}

@Test func LRCX写出再读回不丢逐字停顿译文和结束时间() throws {
    let line = try #require(LyricLine(words: [
        LyricWord(text: "So ", start: 61.25, end: 61.5),
        LyricWord(text: "far", start: 62, end: 63.125),
    ], translation: "这么远"))
    let lyrics = try #require(Lyrics(lines: [line, LyricLine(text: "[Chorus] 整行", start: 70, end: 75)]))
    #expect(LyricsFormat.lrcx.parse(lyrics.lrcx(title: "t", artist: "a")) == lyrics)
}

@Test func 过滤制作人员和标题但保留像职务的歌词() throws {
    let track = Track(title: "晴天", artist: "周杰伦")
    let texts = [
        "晴天 - 周杰伦", "词：周杰伦", "作曲 Composer：周杰伦", "制作人/编曲：某某", "Mixed by: Someone",
        "我是一个歌手", "鼓声响起：我们出发", "她说：再见", "晴天", "You said: hello",
    ]
    let lyrics = try #require(Lyrics(lines: texts.enumerated().map { LyricLine(text: $1, start: Double($0)) }))
    #expect(LyricsFilter(track: track)(lyrics)?.lines.map(\.text) == Array(texts[5...]))
    #expect(LyricsFilter(track: track, rules: ["再见", "/^you SAID", "/(坏正则", " "])(lyrics)?.lines.map(\.text) == Array(texts[5...6]) + ["晴天"])
    let credits = try #require(Lyrics(lines: [LyricLine(text: "作曲：某某", start: 0), LyricLine(text: "纯音乐，请欣赏", start: 5)]))
    #expect(LyricsFilter(track: track)(credits) == nil)
}

private let dictionaries = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../App/OpenCC")

@Test func 简繁转换按词并保持逐字时间() throws {
    let converter = try ChineseConverter(.traditional, directory: dictionaries)
    let words = ["头", "发", "出", "发", "皇", "后"].enumerated().map { LyricWord(text: $1, start: Double($0), end: Double($0) + 1) }
    let line = try #require(LyricLine(words: words))
    let converted = converter.convert(try #require(Lyrics(lines: [line])))
    #expect(converted.lines[0].words.map(\.text) == ["頭", "髮", "出", "發", "皇", "后"])
    #expect(converted.lines[0].words.map(\.start) == words.map(\.start))
    #expect(try ChineseConverter(.simplified, directory: dictionaries).convert("頭髮乾了 OK") == "头发干了 OK")
}

@Test func 日文歌只转换中文译文() throws {
    let converter = try ChineseConverter(.traditional, directory: dictionaries)
    let lyrics = try #require(Lyrics(lines: [LyricLine(text: "会いたくて声を探す", start: 0, translation: "想见你")]))
    let line = converter.convert(lyrics).lines[0]
    #expect(line.text == "会いたくて声を探す")
    #expect(line.translation == "想見你")
}
