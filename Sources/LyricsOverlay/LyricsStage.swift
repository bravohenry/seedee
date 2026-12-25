import AppKit
import LyricsCore

/// 引擎交给显示层的全部信息。只在换行、拖动、暂停等时刻更新，其间的逐字动画由显示层用时钟自己排好。
public struct LyricsFrame: Equatable {
    public enum Content: Equatable {
        case hidden
        /// 提示文字，例如"拖动到想要的位置"。
        case message(String)
        case searching
        /// 第一句之前先显示歌名。
        case title
        /// 刚知道没有歌词时提示几秒，之后只有一直开着的列表还写着。
        case notFound(isNew: Bool)
        case lyrics(LyricsCursor)
    }

    public var content = Content.hidden
    public var track: Track?
    public var lyrics: Lyrics?
    /// 已经包含提前量。
    public var clock = PlaybackClock(position: 0, hostTime: 0, rate: 0)
    /// `clock` 比播放器快多少。
    public var lead: TimeInterval = 0
    /// 用户给这首歌调过提前量。
    public var isShifted = false
    /// 从封面取的颜色。空表示用设置里的。
    public var accent: LyricsAccent?

    public init() {}

    var titleLine: String { track.map { "\($0.title) · \($0.artist)" } ?? "" }
    static var searchingText: String { String(localized: "正在查找歌词…") }
    static var notFoundText: String { String(localized: "没有找到歌词") }
}

/// 点得到的一个字。
public struct LyricsTarget {
    /// 从什么时候唱。
    public var start: TimeInterval
    /// 鼠标指着时下划线画在这一层的这个位置。放进歌词自己的层里，横移和换行时才跟得上。
    var layer: CALayer
    var underline: CGRect
}

/// 一种歌词外观。引擎和窗口都不知道它长什么样。
@MainActor
public protocol LyricsStage: AnyObject {
    var view: NSView { get }
    /// 用户选定的歌词中心，`view` 坐标。内容放不下时由外观自己收进 `view` 里。
    var anchor: CGPoint { get set }
    /// 此刻看得见的内容所占的区域，`view` 坐标。什么都没显示时为空。
    var contentFrame: CGRect { get }
    /// `view` 四周留给影子的边，内容不会画到这里。
    var margin: CGFloat { get }
    /// 主界面打开着：暂停也不收起，调整外观时才看得到结果；周围压暗了，深色底板要亮一些。
    var isInSpotlight: Bool { get set }
    /// 正在点字对齐：暂停和间奏也不收起，底板描一圈白边。
    var isAligning: Bool { get set }
    /// 在给定的范围内，这个外观需要多大的窗口。
    func size(fitting available: CGSize) -> CGSize
    func render(_ frame: LyricsFrame)
    /// 这一点上的字，`view` 坐标。
    func word(at point: CGPoint) -> LyricsTarget?
    /// 这一点上是第几句。只有能点着跳转的外观才有。
    func line(at point: CGPoint) -> Int?
    /// 鼠标移到这里，空表示离开了。
    func hover(at point: CGPoint?)
}

extension LyricsStage {
    public var margin: CGFloat { 0 }
    public func line(at point: CGPoint) -> Int? { nil }
    public func hover(at point: CGPoint?) {}
}

/// 用户可以切换的显示模式。新增一种：加一个 case，再写它的 `LyricsStage`。
public enum LyricsMode: String, Codable, CaseIterable, Sendable {
    case classic, list, ticker

    public var title: LocalizedStringResource {
        switch self {
        case .classic: "经典"
        case .list: "列表"
        case .ticker: "跑马灯"
        }
    }
}

extension OverlayStyle {
    @MainActor
    func makeStage() -> any LyricsStage {
        switch mode {
        case .classic: ClassicStage(style: self)
        case .list: ListStage(style: self)
        case .ticker: TickerStage(style: self)
        }
    }
}
