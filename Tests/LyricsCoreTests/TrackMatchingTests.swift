import Testing
@testable import LyricsCore

private func score(_ title: String, _ artist: String, _ duration: Double?, vs candidate: String, _ artists: [String], _ candidateDuration: Double?) -> Double? {
    TrackMatching.score(
        Track(title: title, artist: artist), duration: duration,
        titles: [candidate], artists: artists, candidateDuration: candidateDuration)
}

@Test func 简繁大小写与合作歌手写法不影响匹配() {
    #expect(score("愛在西元前", "周杰倫", 234, vs: "爱在西元前", ["周杰伦"], 234.6) == 1)
    #expect(score("Get Lucky (feat. Pharrell Williams)", "Daft Punk", 369, vs: "get lucky", ["Daft Punk, Pharrell Williams & Nile Rodgers"], 370) == 1)
    #expect(score("Hey Jude - Remastered 2015", "The Beatles", 425, vs: "Hey Jude", ["The Beatles"], 425) != nil)
}

@Test func 版本不同时拒绝() {
    #expect(score("晴天", "周杰伦", 269, vs: "晴天 (Live)", ["周杰伦"], 269) == nil)
    #expect(score("晴天", "周杰伦", 269, vs: "晴天 (伴奏)", ["周杰伦"], 269) == nil)
    #expect(score("晴天 (現場)", "周杰伦", 269, vs: "晴天 (Live)", ["周杰伦"], 269) != nil)
    #expect(score("Get Lucky", "Daft Punk", 369, vs: "Get Lucky", ["Daft Punk"], 248) == nil)
}

@Test func 歌名里本来就有版本词时不误判() {
    #expect(score("Live Forever", "Oasis", 276, vs: "Live Forever", ["Oasis"], 276) == 1)
}

@Test func 同名不同歌手时拒绝() {
    #expect(score("晴天", "周杰伦", 269, vs: "晴天", ["关诗敏"], 269) == nil)
    #expect(score("Hello", "Adele", 295, vs: "Hello", ["Lionel Richie"], 295) == nil)
}

@Test func 歌手名全是符号时照原样比较() {
    #expect(score("CARNIVAL", "¥$", 264, vs: "CARNIVAL", ["¥$", "Kanye West", "Ty Dolla $ign"], 264) == 1)
    #expect(score("CARNIVAL", "¥$", 264, vs: "CARNIVAL", ["!!!"], 264) == nil)
}

@Test func 歌手文字不同只在时长吻合时接受() {
    #expect(score("晴天", "Jay Chou", 269, vs: "晴天", ["周杰伦"], 270) != nil)
    #expect(score("晴天", "Jay Chou", 269, vs: "晴天", ["周杰伦"], 273) == nil)
    #expect(score("晴天", "Jay Chou", 269, vs: "晴天", ["周杰伦"], nil) == nil)
}

@Test func 别名对得上就算同一位歌手对不上就是另一个人() {
    #expect(score("好不容易 (《華燈初上》片尾曲)", "Accusefive", 295, vs: "好不容易", ["告五人", "Accusefive"], 295.5) != nil)
    #expect(score("少女的祈禱 (Live)", "Miriam Yeung", 230, vs: "少女的祈祷(Live)", ["张智霖", "Julian Cheung"], 231) == nil)
    #expect(score("唯一", "Leehom Wang", 262, vs: "唯一", ["Wang Leehom"], 262) == 1)
    // 同一个人的两个英文名，没有把握但不拒绝；两个都只有英文名的人同姓，不是同一个人。
    #expect(TrackMatching.score(
        Track(title: "Happier", artist: "Yanzi Sun"), duration: 276, titles: ["比较幸福", "Happier"], artists: ["孙燕姿", "Stefanie Sun"], candidateDuration: 276) == 0.6)
    #expect(score("Runaway", "Michael Jackson", 215, vs: "Runaway", ["Janet Jackson"], 215) == nil)
    #expect(score("好心分手", "Hacken Lee", 180, vs: "好心分手", ["卢巧音 & Candy Lo"], 180) == nil)
}

@Test func 中文歌手翻唱的英文歌不算同一首() {
    #expect(score("Someone You Loved", "Lewis Capaldi", 182, vs: "Someone You Loved", ["七元"], 182) == nil)
    #expect(score("晴天", "Jay Chou", 269, vs: "晴天", ["周杰伦"], 269) == 0.6)
}

@Test func 加速版减速版和不同人的混音不是同一个版本() {
    #expect(score("1901 (L'Aiglon Remix)", "Phoenix", 192, vs: "1901(Saycet Remix)", ["Saycet", "Phoenix"], 191) == nil)
    #expect(score("Lost In Japan (Remix)", "Shawn Mendes & Zedd", 201, vs: "Lost In Japan - Remix(Explicit)", ["Shawn Mendes", "Zedd"], 201) == 1)
    #expect(score("Escape From Tokyo (Sped Up)", "Rei Fukutomi", 122, vs: "Escape From Tokyo (Slowed Down)", ["Rei Fukutomi"], 122) == nil)
}

@Test func 现场和换语言的版本要更严() {
    #expect(score("SOLO", "JENNIE", 170, vs: "SOLO", ["JENNIE"], 176) != nil)
    #expect(score("SOLO (Live)", "JENNIE", 170, vs: "SOLO (Live)", ["JENNIE"], 176) == nil)
    #expect(score("Confidence (Live in Melbourne)", "Ocean Alley", 247, vs: "Confidence (Triple J Live at the Wireless)", ["Ocean Alley"], 244) == nil)
    #expect(score("If I Ain't Got You", "Alicia Keys", 229, vs: "If I Ain't Got You (Spanish Version)", ["Alicia Keys"], 229) == nil)
    #expect(score("SPACE MAN (Apple Music Home Session)", "Sam Ryder", 213, vs: "SPACE MAN", ["Sam Ryder"], 217) == nil)
}

@Test func 搜索时去掉附加说明但留下版本() {
    func search(_ title: String) -> String { TrackMatching.searchTitle(of: Track(title: title, artist: "x")) }
    #expect(search("說好不哭 (feat. 五月天阿信)") == "說好不哭")
    #expect(search("光年之外 (電影《太空旅客》中文主題曲)") == "光年之外")
    #expect(search("Here Comes The Sun - Remastered 2009") == "Here Comes The Sun")
    #expect(search("年度之歌 (Live)") == "年度之歌 (Live)")
    #expect(search("[A]ddiction") == "[A]ddiction")
}

@Test func 能匹配的歌名都通过前缀筛选() {
    let titles = ["晴天", "晴天 (电影主题曲)", "晴天 - Remastered 2011", "晴天 (feat. 某人)", "晴天 (Live)", "晴天（現場版）", "(Everything I Do) I Do It for You", "Live Forever"]
    for wanted in titles {
        for candidate in titles where score(wanted, "x", 200, vs: candidate, ["x"], 200) != nil {
            #expect(TrackMatching.fold(candidate).hasPrefix(TrackMatching.titlePrefix(of: Track(title: wanted, artist: "x"))), "\(wanted) / \(candidate)")
        }
    }
}
