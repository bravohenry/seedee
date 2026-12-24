import AppKit
import LyricsCore
import LyricsOverlay
import NowPlaying
import Observation

/// 主面板的内容：右上一张大碟，碟下一条读数，再下两排键，左边一列样式键。
/// 只读 `LyricsController`、系统音量和设置，不碰播放器。
@MainActor
final class PanelView: NSView {
    private let controller: LyricsController
    private let settings: SettingsStore
    private let sounds: PanelSounds
    private let systemVolume: SystemVolume
    private let openSettings: () -> Void
    private let align: () -> Void

    /// 设计稿上的一点在屏幕上占多少点，取放得下的最大一档。这几档在 2 倍屏上，键和窗的边都落在整像素上。
    /// 留 196 点给面板下面的歌词：默认字号折成两行带翻译高 164，离面板 16，上下离屏幕边各 8。
    static func zoom(on screen: CGRect) -> CGFloat {
        [1.5, 1.25].first { PanelArt.size.height * $0 + 196 <= screen.height } ?? 1
    }
    private let zoom: CGFloat

    /// 所有图层都在这块画布上，原点在左上角。能操作的控件是盖在上面的透明视图。
    private let canvas = PanelLayer()
    private var art: PanelArt?
    private var timer: Timer?
    private var pausedAt: TimeInterval?

    /// 应用启动后第一次打开面板，数码管先逐个点亮名字，再换成时间。动了面板就马上换。
    private static let name = "SEEdEE"
    private static let greeting = (delay: 0.24, letter: 0.08, hold: 0.7)
    private static var hasGreeted = false
    private var greetsSince: TimeInterval?
    private var touchMonitor: Any?

    private var disc: PanelDisc!
    private var styleKeys: [(style: Style, key: PanelKey, lamp: PanelLayer)] = []
    private var translation: (key: PanelKey, lamp: PanelLayer)!
    private var shuffle, loop: (key: PanelKey, lamp: PanelLayer, label: PanelLayer)!
    private var play, previous, next, tap: PanelKey!
    private var knob, volume: PanelKnob!
    private var desktop: PanelSwitch!
    private var offsetLabel, volumeLabel, volumeScale: PanelLayer!
    private let title = PanelLayer(), position = PanelLayer(), offset = PanelLayer(), focus = PanelLayer()
    private var positionText: PanelReadout!, offsetText: PanelReadout!, titleText: PanelReadout!

    private var shownTitle: [String] = []
    private var shownPosition: [PanelTube.Part] = []
    private var shownOffset: [PanelTube.Part] = []
    private var shownTotal: String??
    /// 碟的角度是 `base` 加上每秒 30 度。换歌时接着原来的角度转，印上新碟面时才转正。
    private var base = 0.0
    private var shownTrack: Track?
    private var shownClock = PlaybackClock(position: 0, hostTime: 0, rate: 0)
    private var pendingFace: Task<Void, Never>?

    /// 左边一列键。
    private enum Style: String, CaseIterable {
        case classic, bare, vertical, list, ticker
        var word: String.LocalizationValue {
            switch self {
            case .classic: "经典"
            case .bare: "描边"
            case .vertical: "竖排"
            case .list: "列表"
            case .ticker: "跑马灯"
            }
        }
    }

    init(
        zoom: CGFloat, controller: LyricsController, settings: SettingsStore, sounds: PanelSounds, volume: SystemVolume,
        openSettings: @escaping () -> Void, align: @escaping () -> Void
    ) {
        (self.zoom, systemVolume) = (zoom, volume)
        (self.controller, self.settings, self.sounds, self.openSettings, self.align) = (controller, settings, sounds, openSettings, align)
        super.init(frame: CGRect(x: 0, y: 0, width: PanelArt.size.width * zoom, height: PanelArt.size.height * zoom))
        // 里面一律用设计稿的坐标，放大只在这里。
        setBoundsSize(PanelArt.size)
        canvas.isGeometryFlipped = true
        canvas.frame = bounds
        // AppKit 会改视图自己图层的翻转，所以画布另放一层。
        let host = NSView(frame: bounds)
        host.layer = PanelLayer()
        host.wantsLayer = true
        host.layer?.addSublayer(canvas)
        addSubview(host)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Seedee")
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    override var isFlipped: Bool { true }
    override var fittingSize: NSSize { frame.size }
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        guard let window else { return endGreeting() }
        window.autorecalculatesKeyViewLoop = true
        let greets = !Self.hasGreeted
        if greets { startGreeting() }
        rebuildIfNeeded()
        if greets {
            // 第一次画零件要一会儿，画完才开始计时。
            greetsSince = CACurrentMediaTime()
            tick()
        }
        window.makeFirstResponder(self)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if window != nil { rebuildIfNeeded() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if window != nil { rebuildIfNeeded() }
    }

    /// 没有选中任何控件时，空格是播放，左右键转碟。
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49: play.keyDown(with: event)
        case 123, 124: if disc.isEnabled { disc.keyDown(with: event) }
        default: super.keyDown(with: event)
        }
    }
    override func keyUp(with event: NSEvent) { if event.keyCode == 49 { play.keyUp(with: event) } }

    // MARK: 摆放

    /// 换到倍数不同的屏幕，或系统换了深浅模式，全部重画。
    private func rebuildIfNeeded() {
        let scale = (window?.backingScaleFactor ?? 2) * zoom
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        guard art?.scale != scale || art?.isDark != isDark else { return }
        let art = PanelArt.shared(scale: scale, isDark: isDark)
        self.art = art
        canvas.sublayers = nil
        subviews.dropFirst().forEach { $0.removeFromSuperview() }
        styleKeys = []
        (shownTitle, shownPosition, shownOffset, shownTotal) = ([], [], [], nil)
        build(art)
        update()
    }

    private func build(_ art: PanelArt) {
        func word(_ key: String.LocalizationValue) -> String { PanelArt.word(key) }
        let windows = [CGRect(x: 140, y: 402, width: 160, height: 24), CGRect(x: 320, y: 402, width: 100, height: 24)].map(art.snapped)
        let translationLabel = art.lampLabel(word("翻译"), centeredAt: 160)
        put(art.board(.init(
            left: Style.allCases.enumerated().map { (word($1.word), 73, 205 + CGFloat($0) * 50) }
                + [(word("翻译"), translationLabel.text, 443)],
            centered: [(word("桌面歌词"), 160, 547)],
            underlined: [(word("时间"), 140, 92), (word("第几句"), 238, 62), (word("偏移"), 320, 100)],
            windows: windows)))
        offsetLabel = put(art.label(word("偏移"), centeredAt: 340, top: 443))
        volumeLabel = put(art.label(word("音量"), centeredAt: 400, top: 443))

        disc = add(PanelDisc(art: art, label: String(localized: "播放位置，转动碟片")))
        disc.onScrub = { [weak self] degrees in
            self?.controller.scrub(by: degrees / PanelDisc.degreesPerSecond)
            self?.sounds.disc(degrees: degrees)
        }
        disc.onRelease = { [weak self] in
            self?.controller.endScrub()
            self?.sounds.discReleased()
        }
        disc.onSkip = { [weak self] seconds in
            self?.controller.skip(by: seconds)
            self?.sounds.discSkipped(degrees: seconds * PanelDisc.degreesPerSecond)
        }
        canvas.addSublayer(title)

        for (index, style) in Style.allCases.enumerated() {
            let y = art.snapped(196 + CGFloat(index) * 50)
            let key = key(.black, .icon(style.rawValue), 20, y, isSmall: true, label: word(style.word), role: .radioButton) { [weak self] in
                self?.choose(style)
            }
            styleKeys.append((style, key, lamp(at: CGPoint(x: 62.5, y: y + 11.5))))
        }
        key(.black, .word(word("设置")), 20, 460, label: String(localized: "打开设置")) { [weak self] in self?.openSettings() }

        translation = (key(.gray, .sample, 140, 460, label: String(localized: "翻译"), role: .checkBox) { [weak self] in
            guard let self else { return }
            let isOn = showsTranslation
            settings.value.overlay.prefersTranslation = !isOn
            if !isOn { settings.value.overlay.isSingleLine = false }
        }, lamp(at: CGPoint(x: translationLabel.lamp, y: 446)))
        shuffle = modeKey("shuffle", "随机", 200) { [weak self] in self?.controller.toggleShuffle() }
        loop = modeKey("repeat", "循环", 260) { [weak self] in self?.controller.advanceLoop() }
        knob = add(PanelKnob(at: CGPoint(x: 320, y: 460), art: art, label: String(localized: "歌词偏移，每格 0.05 秒")))
        knob.onTurn = { [weak self] steps in
            guard let self else { return }
            let old = controller.offset
            controller.offset = ((old / Self.offsetStep).rounded() + Double(steps)) * Self.offsetStep
            sounds.knob(steps: Int((abs(controller.offset - old) / Self.offsetStep).rounded()))
        }
        knob.onReset = { [weak self] in self?.controller.offset = 0 }
        volumeScale = put(art.volumeScale, at: CGPoint(x: 380, y: 460))
        volume = add(PanelKnob(at: CGPoint(x: 380, y: 460), art: art, label: String(localized: "音量")))
        volume.onTurn = { [weak self] steps in
            guard let self, let old = systemVolume.level else { return }
            // 指示点跟着手转，一格 12 度，全程 270 度。
            systemVolume.set(old + Double(steps) * 12 / Self.volumeSweep)
            let moved = abs((systemVolume.level ?? old) - old) * Self.volumeSweep / 12
            sounds.knob(steps: Int(moved.rounded(.up)))
        }

        desktop = add(PanelSwitch(
            at: CGPoint(x: 140, y: 520), isOn: settings.value.showsDesktopLyrics, art: art, label: String(localized: "桌面歌词")))
        desktop.onToggle = { [weak self] in
            guard let self else { return }
            settings.value.showsDesktopLyrics.toggle()
            sounds.toggle(settings.value.showsDesktopLyrics)
        }
        tap = key(.gray, .word(word("对齐")), 200, 520, label: String(localized: "点字对齐")) { [weak self] in self?.align() }
        previous = key(.black, .icon("previous"), 260, 520, label: String(localized: "上一首")) { [weak self] in self?.controller.send(.previous) }
        next = key(.black, .icon("next"), 320, 520, label: String(localized: "下一首")) { [weak self] in self?.controller.send(.next) }
        play = key(.blue, .icon("play"), 380, 520, label: String(localized: "播放或暂停")) { [weak self] in
            self?.controller.send(.togglePlayback)
        }

        for (layer, window) in [(position, windows[0]), (offset, windows[1])] {
            canvas.addSublayer(layer)
            layer.frame = window
            layer.contentsScale = art.scale
            put(art.windowShade(width: window.width), at: window.origin)
        }
        titleText = add(PanelReadout(frame: CGRect(x: 20, y: 64, width: 118, height: 64)))
        positionText = add(PanelReadout(frame: windows[0]))
        offsetText = add(PanelReadout(frame: windows[1]))
        focus.isHidden = true
        focus.borderColor = Ink.white().cg
        focus.borderWidth = 2
        let outline = PanelLayer()
        outline.borderColor = Ink(0x191817).cg
        outline.borderWidth = 1
        focus.sublayers = [outline]
        canvas.addSublayer(focus)
    }

    /// 随机和循环：灰键，上面一颗灯。字单独成层，不支持时变淡。
    private func modeKey(
        _ icon: String, _ name: String.LocalizationValue, _ x: CGFloat, press: @escaping () -> Void
    ) -> (PanelKey, PanelLayer, PanelLayer) {
        let (art, text) = (art!, PanelArt.word(name))
        let place = art.lampLabel(text, centeredAt: x + 20)
        let label = put(art.label(text, centeredAt: place.text + art.labelWidth(text) / 2, top: 443))
        return (key(.gray, .icon(icon), x, 460, label: text, role: .checkBox, press: press), lamp(at: CGPoint(x: place.lamp, y: 446)), label)
    }

    static let offsetStep = 0.05
    /// 音量旋钮从最小到最大转多少度。
    private static let volumeSweep = 270.0

    @discardableResult
    private func put(_ sprite: Sprite, at origin: CGPoint = .zero) -> PanelLayer {
        let layer = PanelLayer()
        layer.show(sprite, at: origin)
        canvas.addSublayer(layer)
        return layer
    }

    /// 灯的位置常落在半点上，要对齐到整像素，否则边缘发虚。
    private func lamp(at origin: CGPoint) -> PanelLayer {
        put(art!.lamp(isOn: false), at: art!.snapped(origin))
    }

    private func add<Control: NSView>(_ control: Control) -> Control {
        if let control = control as? PanelControl {
            control.layers.forEach { canvas.addSublayer($0) }
            control.onFocus = { [weak self] in self?.focusChanged($0, $1) }
        }
        addSubview(control)
        return control
    }

    @discardableResult
    private func key(
        _ tone: PanelArt.Tone, _ face: PanelArt.Face, _ x: CGFloat, _ y: CGFloat, isSmall: Bool = false, label: String,
        role: NSAccessibility.Role = .button, press: @escaping () -> Void
    ) -> PanelKey {
        add(PanelKey(
            tone, face, at: CGPoint(x: x, y: y), isSmall: isSmall, art: art!, sounds: sounds, label: label, role: role, press: press))
    }

    private func focusChanged(_ control: PanelControl, _ isFocused: Bool) {
        focus.isHidden = !isFocused
        guard isFocused else { return }
        // 控件外空 2 点，画 2 点白框，再往外 1 点深色。
        focus.frame = control.frame.insetBy(dx: -4, dy: -4)
        focus.cornerRadius = control.focusRadius + 4
        focus.sublayers?.first?.frame = focus.bounds.insetBy(dx: -1, dy: -1)
        focus.sublayers?.first?.cornerRadius = control.focusRadius + 5
    }

    // MARK: 更新

    /// 用到的状态变了就再来一次。
    private func update() {
        guard art != nil, window != nil else { return }
        withObservationTracking { refresh() } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
    }

    private var showsTranslation: Bool { settings.value.overlay.showsTranslation }

    private var style: Style {
        let overlay = settings.value.overlay
        return switch overlay.mode {
        case .list: .list
        case .ticker: .ticker
        case .classic: overlay.isVertical ? .vertical : overlay.isBare ? .bare : .classic
        }
    }

    private func choose(_ style: Style) {
        var overlay = settings.value.overlay
        switch style {
        case .list: overlay.mode = .list
        case .ticker: overlay.mode = .ticker
        case .classic, .bare, .vertical:
            overlay.mode = .classic
            overlay.isVertical = style == .vertical
            // 竖排时保留有没有底板的选择，只有明确选了经典或描边才改。
            if style != .vertical { overlay.isBare = style == .bare }
        }
        settings.value.overlay = overlay
    }

    private func refresh() {
        guard let art else { return }
        let (track, clock) = (controller.track, controller.clock)
        let hasLyrics = controller.lyrics != nil
        let isSearching = controller.status == .searching

        for (style, key, lamp) in styleKeys { light(lamp, key, style == self.style) }
        light(translation.lamp, translation.key, showsTranslation)
        // 命令到不了正在跟的播放器时，控制播放的都变淡，免得按了没反应。
        let (controls, level) = (controller.controls, systemVolume.level)
        for key in [play, previous, next] { key?.isEnabled = controls.isReachable }
        loop.key.face = .icon(controls.loop == .one ? "repeat-one" : "repeat")
        for (item, isSupported, isOn) in [
            (shuffle!, controls.shuffles != nil, controls.shuffles == true), (loop!, controls.loop != nil, controls.loop != .off),
        ] {
            item.key.isEnabled = track != nil && isSupported
            item.label.opacity = item.key.isEnabled ? 1 : 0.32
            light(item.lamp, item.key, item.key.isEnabled && isOn)
        }
        if controls.loop == .one { loop.key.setAccessibilityValue(String(localized: "单曲循环")) }
        volume.isEnabled = level != nil
        volume.setAccessibilityValue((level ?? 0).formatted(.percent.precision(.fractionLength(0))))
        for layer in [volumeLabel, volumeScale] { layer?.opacity = volume.isEnabled ? 1 : 0.32 }
        // 和常见的音量旋钮一样，从左下转到右下。
        volume.point(at: ((level ?? 0) - 0.5) * Self.volumeSweep)
        desktop.set(settings.value.showsDesktopLyrics)

        let titles = [track?.title ?? PanelArt.word("没有在播放"), track?.artist ?? "", lyricsState]
        if titles != shownTitle {
            shownTitle = titles
            title.show(art.title(titles[0], artist: titles[1], status: titles[2]))
            titleText.setAccessibilityLabel(titles.filter { !$0.isEmpty }.joined(separator: "，"))
        }

        let canShift = track != nil && (hasLyrics || isSearching)
        knob.isEnabled = canShift
        offsetLabel.opacity = canShift ? 1 : 0.32
        tap.isEnabled = hasLyrics
        knob.point(at: controller.offset / Self.offsetStep * 12)
        let seconds = offsetReading
        knob.setAccessibilityValue(seconds)
        offsetText.setAccessibilityLabel(String(localized: "偏移 \(seconds) 秒"))

        play.face = .icon(track != nil && !clock.isPaused ? "pause" : "play")
        if track != nil, clock.isPaused { pausedAt = pausedAt ?? CACurrentMediaTime() } else { pausedAt = nil }
        disc.isEnabled = track != nil && controls.isReachable
        let total = controller.query?.duration.map(Self.time)
        if shownTotal != .some(total) {
            shownTotal = .some(total)
            disc.printTotal(total)
        }
        updateDisc(track, clock)
        tick()
    }

    private func light(_ lamp: PanelLayer, _ key: PanelKey, _ isOn: Bool) {
        lamp.contents = art?.lamp(isOn: isOn).image
        key.setAccessibilityValue(isOn)
    }

    /// 歌名下面的第三行。
    private var lyricsState: String {
        guard controller.track != nil else {
            return controller.status == .adapterFailed ? PanelArt.word("读不到播放信息") : ""
        }
        switch controller.status {
        case .searching: return PanelArt.word("正在找歌词")
        case .hidden: return PanelArt.word("这首歌不显示歌词")
        case .instrumental: return PanelArt.word("纯音乐 · 没有歌词")
        case .offline: return PanelArt.word("连不上歌词服务")
        case .showing(_, let isWordSynced):
            let sync = isWordSynced ? PanelArt.word("逐字歌词") : PanelArt.word("逐行歌词")
            let translations = controller.lyrics?.lines.compactMap(\.translation).filter { !$0.isEmpty } ?? []
            guard !translations.isEmpty else { return sync }
            // 中文歌也可能配英文翻译。
            let isChinese = translations.contains { $0.contains(/\p{Han}/) && !$0.contains(/[\p{Hiragana}\p{Katakana}]/) }
            return sync + " · " + (isChinese ? PanelArt.word("中文翻译") : PanelArt.word("有翻译"))
        default: return PanelArt.word("没有找到歌词")
        }
    }

    // MARK: 碟

    private func updateDisc(_ track: Track?, _ clock: PlaybackClock) {
        let now = CACurrentMediaTime()
        if track != shownTrack {
            base += (shownClock.position(at: now) - clock.position(at: now)) * PanelDisc.degreesPerSecond
            shownTrack = track
        }
        shownClock = clock
        // 三个都要读到，任何一个变了才会再来。
        let (cover, isMissing) = (controller.artwork.image, controller.artwork.isMissing)
        let face: PanelArt.DiscFace = cover.map { .cover($0) } ?? (track != nil && isMissing ? .blue : .silver)
        pendingFace?.cancel()
        if face == .silver, disc.face != nil, disc.face != .silver {
            // 旧碟面先留一会儿，新封面多半马上就到，不用先闪一下光碟。
            pendingFace = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { self?.printDisc(.silver) }
            }
            disc.turn(with: clock, base: base)
        } else {
            printDisc(face)
        }
    }

    private func printDisc(_ face: PanelArt.DiscFace) {
        if face != disc.face, face != .silver { base = -shownClock.position(at: CACurrentMediaTime()) * PanelDisc.degreesPerSecond }
        disc.show(face)
        disc.turn(with: shownClock, base: base)
    }

    // MARK: 读数

    private func startGreeting() {
        Self.hasGreeted = true
        greetsSince = CACurrentMediaTime()
        touchMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.window === self.window else { return }
                self.endGreeting()
                self.tick()
            }
            return event
        }
    }

    private func endGreeting() {
        greetsSince = nil
        if let touchMonitor { NSEvent.removeMonitor(touchMonitor) }
        touchMonitor = nil
    }

    /// 名字亮到第几个字母，下一次什么时候变。开场结束后是空的。
    private func greeting(at now: TimeInterval) -> (letters: Int, next: TimeInterval)? {
        guard let greetsSince else { return nil }
        let (delay, letter, hold) = Self.greeting
        let count = Self.name.count
        let end = greetsSince + delay + Double(count) * letter + hold
        guard now + 0.005 < end else {
            endGreeting()
            return nil
        }
        let letters = Int(((now + 0.005 - greetsSince - delay) / letter).rounded(.down)) + 1
        guard letters < count, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return (count, end) }
        return (max(0, letters), greetsSince + delay + Double(max(0, letters)) * letter)
    }

    private var offsetReading: String { controller.track == nil ? "-.--" : Self.signed(controller.offset) }

    /// 时间一秒变一次，暂停时半秒亮、半秒灭，其余时候不醒来。没有在播放时，时间的位置一直亮着名字。
    private func tick() {
        timer?.invalidate()
        guard window != nil else { return }
        let (now, clock) = (CACurrentMediaTime(), controller.clock)
        let position = max(0, clock.position(at: now))
        // 定时器可能早到一点点。
        let time = controller.track == nil ? "--:--" : Self.time(position + 0.005)
        let line = controller.lyrics == nil ? "---" : String(format: "%03d", (controller.currentLine ?? -1) + 1)
        var next: TimeInterval?
        var isLit = true
        if let pausedAt {
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let half = ((now - pausedAt + 0.005) / 0.5).rounded(.down)
                isLit = Int(half) % 2 == 0
                next = pausedAt + (half + 1) * 0.5
            }
        } else if controller.track != nil {
            next = clock.hostTime(at: (position + 0.005).rounded(.down) + 1)
        }
        var reading = controller.track == nil ? Self.name : time
        let greeting = greeting(at: now)
        if let greeting {
            // 空格画出来是没点亮的一位。
            reading = Self.name.prefix(greeting.letters).padding(toLength: Self.name.count, withPad: " ", startingAt: 0)
            (isLit, next) = (true, greeting.next)
        }
        show([.init(text: reading, right: 85, isLit: isLit), .init(text: line, right: 153, isLit: greeting == nil)], in: self.position, &shownPosition)
        show([.init(text: offsetReading, right: 93, isLit: greeting == nil)], in: offset, &shownOffset)
        positionText.setAccessibilityLabel(controller.track == nil ? "Seedee" : String(localized: "时间 \(time)，第 \(line) 句"))
        disc.setAccessibilityValue(time)
        guard let next else { return }
        let timer = Timer(timeInterval: max(0.001, next - now), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// 内容没变就不重画。
    private func show(_ parts: [PanelTube.Part], in layer: PanelLayer, _ shown: inout [PanelTube.Part]) {
        guard parts != shown, let art else { return }
        shown = parts
        layer.contents = PanelTube.image(width: layer.bounds.width, scale: art.scale, parts: parts)
    }

    private static func time(_ seconds: TimeInterval) -> String { String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
    static func signed(_ seconds: TimeInterval) -> String {
        (seconds > 0.004 ? "+" : seconds < -0.004 ? "-" : "") + String(format: "%.2f", abs(seconds))
    }
}

/// 只给读屏用，画面上的字在图里。
private final class PanelReadout: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
