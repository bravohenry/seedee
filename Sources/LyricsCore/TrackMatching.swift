import Foundation

/// 判断歌词库里的一条记录是不是正在播放的这首歌。宁可不显示，也不显示错的歌词。
public enum TrackMatching {
    /// 0...1，nil 表示不是同一首。`titles` 和 `artists` 可以带上译名和别名，有一个对得上就行。
    public static func score(
        _ track: Track, duration: TimeInterval?,
        titles: [String], artists: [String], candidateDuration: TimeInterval?
    ) -> Double? {
        let wanted = Title(track.title)
        let titleScore = titles.compactMap { candidate -> Double? in
            let candidate = Title(candidate)
            guard !wanted.core.isEmpty, !candidate.core.isEmpty, wanted.versions == candidate.versions else { return nil }
            if wanted.core == candidate.core { return 1 }
            // 都是混音，混音的人不同就是另一首。
            if wanted.versions.contains("remix") { return nil }
            // 副标题写法不一："晴天 (电影主题曲)" 与 "晴天"。
            return wanted.main == candidate.main && !wanted.main.isEmpty ? 0.9 : nil
        }.max()
        guard let titleScore else { return nil }

        let durationScore: Double
        if let duration, let candidateDuration, duration > 0, candidateDuration > 0 {
            switch abs(duration - candidateDuration) {
            case ...2: durationScore = 1
            // 同一首歌的几场现场都叫 Live，差几秒或写的场地不同就是另一场。
            case ...4 where !wanted.versions.contains("live") || titleScore == 1: durationScore = 0.85
            case ...8 where !wanted.versions.contains("live"): durationScore = 0.6
            default: return nil // 差得更多就是另一个版本，时间轴必然对不上
            }
        } else {
            durationScore = 0.85
        }

        let wantedArtists = names(track.artist)
        let candidateArtists = artists.reduce(into: Set<String>()) { $0.formUnion(names($1)) }
        let artistScore: Double
        if !wantedArtists.isDisjoint(with: candidateArtists) {
            artistScore = 1
        } else if titleScore == 1, durationScore == 1, candidateDuration != nil, !isSomeoneElse(track.artist, artists),
                  !(titles + [track.title]).allSatisfy(isLatin) {
            // "Jay Chou" 与 "周杰伦"：文字不同无法比较，只有标题和时长都吻合才接受。
            // 英文歌名不算：中文歌手翻唱英文歌，歌名和时长也都一样。
            artistScore = 0.6
        } else {
            return nil
        }
        return titleScore * durationScore * artistScore
    }

    /// 对方也有同一种文字的名字却对不上，就是另一个人唱的。
    private static func isSomeoneElse(_ artist: String, _ candidates: [String]) -> Bool {
        let people = candidates.flatMap(split)
        let comparable = people.filter { isLatin($0) == isLatin(artist) }
        guard comparable.count < people.count else { return true }
        // 一个人可能有几个英文名：孙燕姿是 "Yanzi Sun"，也是 "Stefanie Sun"。有一个词相同就不能断定是别人。
        func words(_ name: String) -> Set<String> { Set(name.split(separator: " ").map { fold(String($0)) }.filter { !$0.isEmpty }) }
        return !comparable.isEmpty && comparable.allSatisfy { words($0).isDisjoint(with: words(artist)) }
    }

    /// 能通过 `score` 的歌名，`fold` 之后都以它开头。完整比较要跑好几个正则，用它先筛掉绝大多数记录。
    public static func titlePrefix(of track: Track) -> String { Title(track.title).main }

    /// 拿去搜索的歌名。"唯一 (某某电视剧插曲)" 这样的附加说明会让服务端找偏，去掉；"(Live)" 这样的要留着才搜得到那个版本。
    public static func searchTitle(of track: Track) -> String { Title(track.title).search }

    /// 括号和破折号之前的歌名。整个歌名都在括号里时原样返回。
    public static func mainTitle(of track: Track) -> String {
        let title = Title(track.title)
        return title.main.isEmpty ? title.search : title.plainMain
    }

    public static func firstArtist(of track: Track) -> String {
        split(track.artist).first?.trimmingCharacters(in: .whitespaces) ?? track.artist
    }

    /// 手动搜索用的宽松条件，由用户自己判断对不对。歌手留空表示不限。
    public static func isPlausible(_ track: Track, titles: [String], artists: [String]) -> Bool {
        let title = fold(track.title)
        guard !title.isEmpty, titles.contains(where: { fold($0).contains(title) || Title($0).main == Title(track.title).main })
        else { return false }
        let artist = fold(track.artist)
        return artist.isEmpty || artists.contains { fold($0).contains(artist) || !names($0).isDisjoint(with: names(track.artist)) }
    }

    /// 忽略大小写、全半角、简繁和标点。
    public static func fold(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
        let simplified = folded.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? folded
        return String(simplified.unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    /// 合唱的几个人。
    private static func split(_ artist: String) -> [String] {
        artist.replacing(/\s+(?:feat\.?|ft\.?|with|and|x)\s+/.ignoresCase(), with: ",")
            .split(whereSeparator: { ",，、/&;；×•()（）".contains($0) }).map(String.init)
    }

    static func names(_ artist: String) -> Set<String> {
        let parts = split(artist)
        // 姓和名的先后不一："Wang Leehom" 与 "Leehom Wang"。
        let reordered = parts.map { $0.lowercased().split(separator: " ").sorted().joined() }
        // 整串也保留一份："Simon & Garfunkel"、"AC/DC" 本身就是一个名字。
        return Set((parts + reordered + [artist]).map { name in
            let folded = fold(name)
            // "¥$" 和 "!!!" 全是符号，照原样比较。
            return folded.isEmpty ? name.trimmingCharacters(in: .whitespaces) : folded
        }.filter { !$0.isEmpty })
    }

    /// 现场录音。
    public static func isLive(_ track: Track) -> Bool { Title(track.title).versions.contains("live") }

    public static func isLatin(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { $0.value < 0x250 || !$0.properties.isAlphabetic }
    }

    struct Title {
        /// 去掉 feat. 等附加信息后的完整标题。
        var core: String
        /// 括号和破折号之前的部分。
        var main: String
        var versions: Set<String>
        var search: String
        var plainMain: String

        private static let versionKeywords: [String: [String]] = [
            "live": ["live", "session", "现场", "演唱会"],
            "remix": ["remix", "mix)", "dj版", "dj 版"],
            "instrumental": ["instrumental", "off vocal", "karaoke", "伴奏", "纯音乐"],
            "acoustic": ["acoustic", "unplugged", "不插电"],
            "demo": ["demo"],
            "cover": ["cover", "翻唱", "原唱"],
            "fast": ["sped up", "nightcore", "加速"],
            "slow": ["slowed", "降调"],
            "english": ["english ver", "英文版"],
            "japanese": ["japanese ver", "日文版", "日语版"],
            "korean": ["korean ver", "韩文版", "韩语版"],
            "spanish": ["spanish ver"],
            "mandarin": ["mandarin ver", "chinese ver", "国语", "中文版"],
            "cantonese": ["cantonese ver", "粤语"],
        ]

        init(_ raw: String) {
            let title = raw.replacing(/[\(\[（【]\s*(?:feat|ft|with)\b[^\)\]）】]*[\)\]）】]|\s(?:feat|ft)\..*$/.ignoresCase(), with: "")
            let mainPart = title.prefix { !"([（【".contains($0) }.components(separatedBy: " - ").first ?? ""
            // 版本词只在附加部分里算数，歌名本身叫 "Live Forever" 不受影响。
            let suffix = String(title.dropFirst(mainPart.count)).lowercased()
            let simplified = suffix.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? suffix
            versions = Set(Self.versionKeywords.filter { $0.value.contains(where: simplified.contains) }.keys)
            let plain = title.replacing(/[\(\[\-–]\s*(?:\d{4}\s*)?remaster(?:ed)?[^\)\]]*[\)\]]?/.ignoresCase(), with: "")
                .replacing(/[\(\[（|]\s*explicit\s*[\)\]）]/.ignoresCase(), with: "")
            core = TrackMatching.fold(plain)
            main = TrackMatching.fold(mainPart)
            plainMain = mainPart.trimmingCharacters(in: .whitespaces)
            search = versions.isEmpty && !main.isEmpty ? plainMain : plain.trimmingCharacters(in: .whitespaces)
        }
    }
}
