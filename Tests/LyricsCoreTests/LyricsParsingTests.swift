import Testing
@testable import LyricsCore

@Test func LRC一行多个时间标签都生效() throws {
    let lyrics = try #require(LyricsFormat.lrc.parse("[00:30.50][00:10.00]副歌\n[00:20.00]主歌"))
    #expect(lyrics.lines.map(\.text) == ["副歌", "主歌", "副歌"])
    #expect(lyrics.lines.map(\.start) == [10, 20, 30.5])
}

@Test func LRC的offset为正时歌词提前() throws {
    let lyrics = try #require(LyricsFormat.lrc.parse("[offset:+500]\n[01:10.00]a"))
    #expect(lyrics.lines[0].start == 69.5)
}

@Test func LRC空行结束上一句且同时间第二行是译文() throws {
    let lyrics = try #require(LyricsFormat.lrc.parse("[00:01.00]hello\n[00:01.00]你好\n[00:04.00]\n[00:20.00]bye"))
    #expect(lyrics.lines.count == 2)
    #expect(lyrics.lines[0].translation == "你好")
    #expect(lyrics.lines[0].end == 4)
    #expect(lyrics.lines[1].end == nil)
}

@Test func 增强LRC逐字() throws {
    let lyrics = try #require(LyricsFormat.lrc.parse("[00:01.00]<00:01.00>Hello <00:01.60>world<00:02.40>"))
    let line = lyrics.lines[0]
    #expect(line.text == "Hello world")
    #expect(line.words.map(\.start) == [1, 1.6])
    #expect(line.words.map(\.end) == [1.6, 2.4])
}

@Test func Lyricsfile词的结束时间由下一个词补上() throws {
    let yaml = """
    version: '1.0'
    lines:
    - text: 'it''s me: hi'
      start_ms: 1000
      end_ms: 3000
      words:
      - text: 'it''s '
        start_ms: 1000
      - text: 'me: '
        start_ms: 1500
        end_ms: 1800
      - text: hi
        start_ms: 2000
    - text: line only
      start_ms: 5000
    """
    let lyrics = try #require(LyricsFormat.lyricsfile.parse(yaml))
    #expect(lyrics.lines[0].text == "it's me: hi")
    #expect(lyrics.lines[0].words.map(\.end) == [1.5, 1.8, 3])
    #expect(lyrics.lines[1].words.isEmpty)
}

@Test func TTML保留词间空格并排除和声与音译() throws {
    let ttml = """
    <tt xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>
    <p begin="01:00.500" end="01:04.000"><span begin="01:00.500" end="01:01.000">So</span> \
    <span begin="01:01.200" end="01:02.000">far</span>\
    <span ttm:role="x-bg"><span begin="01:02.000" end="01:03.000">(ooh)</span></span>\
    <span ttm:role="x-translation" xml:lang="zh-CN">这么远</span><span ttm:role="x-roman">so fa</span></p>
    <p begin="1:01:05.000" end="1:01:06.000">整行</p></div></body></tt>
    """
    let lyrics = try #require(LyricsFormat.ttml.parse(ttml))
    #expect(lyrics.lines[0].text == "So far")
    #expect(lyrics.lines[0].words.map(\.start) == [60.5, 61.2])
    #expect(lyrics.lines[0].translation == "这么远")
    #expect(lyrics.lines[1].start == 3665)
    #expect(lyrics.lines[1].text == "整行")
}

@Test func 多种译文时按用户的常用语言挑一种() {
    let spans = [("de", "Licht"), ("zh-Hans", "晨光里"), ("zh-Hant", "晨光裡"), ("en", "light")]
        .map { "<span ttm:role=\"x-translation\" xml:lang=\"\($0)\">\($1)</span>" }.joined()
    let ttml = "<tt><body><p begin=\"1\" end=\"2\"><span begin=\"1\" end=\"2\">光</span>\(spans)</p></body></tt>"
    func translation(_ languages: String...) -> String? { TTMLParser.parse(ttml, languages: languages)?.lines[0].translation }
    #expect(translation("en-US", "zh-Hans-CN") == "light")
    #expect(translation("zh-Hans-CN", "en-US") == "晨光里")
    #expect(translation("zh-Hant-TW") == "晨光裡")
    #expect(translation("zh-HK") == "晨光裡")
    #expect(translation("ja-JP", "en-GB") == "light")
    #expect(translation("ja-JP") == "Licht")
}

@Test func 光标在换行间奏和结尾处正确() throws {
    let lyrics = try #require(Lyrics(lines: [
        LyricLine(text: "一", start: 10, end: 12),
        LyricLine(text: "二", start: 13, end: 15),
        LyricLine(text: "三", start: 40, end: 42),
    ]))
    #expect(lyrics.cursor(at: 9.99) == LyricsCursor(current: nil, next: 0, until: 10))
    #expect(lyrics.cursor(at: 10) == LyricsCursor(current: 0, next: 1, until: 13))
    #expect(lyrics.cursor(at: 12.9).current == 0) // 间隔短，停在原句
    #expect(lyrics.cursor(at: 15.5) == LyricsCursor(current: 1, next: 2, until: 16))
    #expect(lyrics.cursor(at: 20) == LyricsCursor(current: nil, next: 2, until: 40))
    #expect(lyrics.cursor(at: 43) == LyricsCursor(current: nil, next: nil, until: nil))
}

@Test func 整句只有一个时间点的不算逐字() throws {
    func lyrics(_ words: [String]) throws -> Lyrics {
        let words = words.enumerated().map { LyricWord(text: $1, start: Double($0), end: Double($0) + 1) }
        let line = try #require(LyricLine(words: words))
        return try #require(Lyrics(lines: [line]))
    }
    #expect(try !lyrics(["窗邊的舊相機把雨天都收著"]).isWordSynced)
    #expect(try !lyrics(["踩著單車繞過港口 ", "我聽見汽笛慢慢走遠"]).isWordSynced)
    #expect(try lyrics(["窗", "边", "的", "旧", "相", "机"]).isWordSynced)
    #expect(try lyrics(["Don't ", "stop ", "me ", "now"]).wordTiming == 1)
}

@Test func 网易云逐字歌词跳过制作信息且正文里可以有括号() throws {
    let yrc = """
    {"t":0,"c":[{"tx":"作词: "},{"tx":"某某"}]}
    [68520,3810](68520,730,0)眼(69250,910,0)神 (70160,500,0)(oh)
    [80000,900](80000,400,0)Hey (80400,500,0)you
    """
    let lyrics = try #require(LyricsFormat.yrc.parse(yrc))
    #expect(lyrics.lines.map(\.text) == ["眼神 (oh)", "Hey you"])
    #expect(lyrics.lines[0].words.map(\.start) == [68.52, 69.25, 70.16])
    #expect(lyrics.lines[0].words.map(\.end) == [69.25, 70.16, 70.66])
    #expect(lyrics.lines[0].end == 72.33)
}

@Test func 译文配到时间最近的一句上() throws {
    let lyrics = try #require(LyricsFormat.lrc.parse("[00:01.00]one\n[00:01.60]two\n[00:05.00]la la\n[00:09.00]four"))
    let other = try #require(LyricsFormat.lrc.parse("[00:01.00]\n[00:01.45]二\n[00:05.00]//\n[00:09.80]太远"))
    #expect(lyrics.translated(by: other).lines.map(\.translation) == [nil, "二", nil, nil])
}
