import AppKit
import LyricsOverlay
import LyricsSources
import NowPlaying
import SwiftUI

@main
@MainActor
final class SeedeeApp: NSObject, NSApplicationDelegate {
    let settings = SettingsStore()
    var controller: LyricsController!
    var overlay: OverlayWindow!
    private var statusItem: NSStatusItem!
    private var hotKeys: HotKeys!
    private var frame = LyricsFrame()
    private let windows = AppWindows()
    /// 自己构建的版本没有更新地址，这里是空的。
    private(set) var updates: Updates?
    private var mainPanel: MainPanel!
    private var alignBar: AlignBar!
    /// 主界面关上后开始点字对齐。
    private var alignsNext = false
    private let volume = SystemVolume()
    private let sounds = PanelSounds(directory: Bundle.main.url(forResource: "Sounds", withExtension: nil))
    private var workspaceObservers: [any NSObjectProtocol] = []
    private var isDisplayAsleep = false

    static func main() {
        let app = NSApplication.shared
        let delegate = SeedeeApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let framework = Bundle.main.privateFrameworksURL?.appending(path: "MediaRemoteAdapter.framework"),
              let library = try? LyricsLibrary(userDirectory: settings.value.userDirectory) else {
            fatalError("应用包不完整，请用 scripts/build-app.sh 构建")
        }
        NSApp.mainMenu = Self.editingMenu()
        if Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil { updates = Updates() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = Self.menuBarIcon()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])

        overlay = OverlayWindow(style: settings.value.overlay)
        updateOverlayVisibility()
        controller = LyricsController(
            library: library, nowPlaying: NowPlayingStream(script: script, framework: framework), settings: settings
        ) { [weak self] in self?.render($0) }

        overlay.onPickLine = { [weak self] in self?.controller.seek(toLine: $0) }
        overlay.onPickWord = { [weak self] in self?.controller.align(to: $0, tappedAt: $1) }
        alignBar = AlignBar(controller: controller) { [weak self] in self?.stopAligning() }
        overlay.onAlignmentLayout = { [weak self] in self?.alignBar.show(beside: $0, in: $1, isAnimated: $2) }

        mainPanel = MainPanel { [unowned self] screen in
            PanelView(zoom: PanelView.zoom(on: screen), controller: controller, settings: settings, sounds: sounds, volume: volume, openSettings: { [weak self] in
                self?.mainPanel.close()
                self?.openSettings()
            }, align: { [weak self] in
                self?.alignsNext = true
                self?.settings.value.showsDesktopLyrics = true
                self?.mainPanel.close()
            })
        }
        sounds.update(isOn: settings.value.playsSounds, volume: settings.value.soundVolume)

        mainPanel.onOpen = { [weak self] panel, screen in
            self?.sounds.panelOpened()
            self?.stopAligning()
            self?.updateArtworkNeed()
            self?.controller.wantsModes = true
            return self?.overlay.enterSpotlight(level: MainPanelDesign.lyricsLevel, avoiding: .init(
                panel: panel, screen: screen, gap: MainPanelDesign.lyricsGap, minimumGap: MainPanelDesign.minimumLyricsGap,
                edge: MainPanelDesign.screenEdge)) ?? 0
        }
        mainPanel.onClose = { [weak self] in
            self?.sounds.panelClosed()
            self?.updateArtworkNeed()
            self?.controller.wantsModes = false
            self?.overlay.returnHome()
        }
        mainPanel.onClosed = { [weak self] in
            guard let self else { return }
            overlay.leaveSpotlight()
            if alignsNext { overlay.isAligning = true }
            alignsNext = false
        }

        hotKeys = HotKeys { [weak self] in self?.perform($0) }
        hotKeys.register(settings.value.shortcuts)
        settings.onChange = { [weak self] in self?.settingsChanged(from: $0, to: $1) }

        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateStatusItemVisibility() }
            })
        }
        for (name, isAsleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isDisplayAsleep = isAsleep
                    self?.updateOverlayVisibility()
                }
            })
        }
        updateStatusItemVisibility()
        updateArtworkNeed()
    }

    func applicationWillTerminate(_ notification: Notification) { controller.stop() }

    /// 菜单栏图标收起后，再次打开应用是进入主界面的唯一入口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        mainPanel.open()
        return false
    }

    private func settingsChanged(from old: Settings, to new: Settings) {
        overlay.style = new.overlay
        sounds.update(isOn: new.playsSounds, volume: new.soundVolume)
        updateOverlayVisibility()
        if !new.showsDesktopLyrics { stopAligning() }
        if old.shortcuts != new.shortcuts { hotKeys.register(new.shortcuts) }
        windows.setFloating(new.isLyricsWindowPinned, .lyrics)
        updateStatusItemVisibility()
        updateStatusItemTitle()
        updateArtworkNeed()
        controller.settingsChanged(from: old, to: new)
    }

    /// 屏幕睡着时常常还在放歌，这时不用画歌词。
    private func updateOverlayVisibility() { overlay.isVisible = settings.value.showsDesktopLyrics && !isDisplayAsleep }

    private func updateArtworkNeed() {
        controller.artwork.isWanted = mainPanel.isOpen || (settings.value.showsDesktopLyrics && settings.value.overlay.followsArtwork)
    }

    /// 左键打开主界面，右键或按住 Control 点出菜单。
    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true else {
            // 主界面开着时双击图标，第一下点在遮罩上关掉了它，第二下不要又打开。
            if event?.type == .leftMouseDown, event?.clickCount ?? 0 > 1 { return }
            return mainPanel.open()
        }
        // 一直挂着菜单的话，左键也会弹菜单，所以只在这一次点击里挂上。
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    /// 应用图标的布局画成细线：上面一条窗，右下一个碟心。线和边都落在整点上，1 倍屏也不糊。
    private static func menuBarIcon() -> NSImage {
        let image = NSImage(size: CGSize(width: 16, height: 18), flipped: true) { @Sendable _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(Painter.shape(CGRect(x: 1.5, y: 2.5, width: 13, height: 13), radius: 2.75))
            context.strokePath()
            context.addPath(Painter.shape(CGRect(x: 4, y: 5, width: 8, height: 3), radius: 0.75))
            context.addEllipse(in: CGRect(x: 9, y: 10, width: 3, height: 3))
            context.fillPath()
            return true
        }
        // 系统按菜单栏的深浅给它上色。
        image.isTemplate = true
        image.accessibilityDescription = "Seedee"
        return image
    }

    // MARK: 菜单栏歌词

    private func render(_ frame: LyricsFrame) {
        self.frame = frame
        overlay.render(frame)
        if frame.track == nil { stopAligning() }
        updateStatusItemTitle()
    }

    /// 图标始终在，歌词跟在它后面。太长会把别的图标挤掉，刘海屏上甚至整个消失，所以限制宽度。
    private func updateStatusItemTitle() {
        var text = ""
        if settings.value.showsMenuBarLyrics, case .lyrics(let cursor) = frame.content, let current = cursor.current, let lyrics = frame.lyrics,
           !frame.clock.isPaused || !settings.value.overlay.hidesWhenPaused {
            text = Self.truncated(lyrics.lines[current].text, to: 260)
        }
        guard let button = statusItem.button, button.title != text else { return }
        button.title = text
        button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
    }

    private static func truncated(_ text: String, to width: CGFloat) -> String {
        func fits(_ text: String) -> Bool { (text as NSString).size(withAttributes: [.font: NSFont.menuBarFont(ofSize: 0)]).width <= width }
        guard !fits(text) else { return text }
        var text = text
        while !text.isEmpty, !fits(text + "…") { text.removeLast() }
        return text + "…"
    }

    private func updateStatusItemVisibility() {
        let isVisible = !settings.value.hidesWithoutPlayer || Players.isRunning(settings.value.player)
        if statusItem.isVisible != isVisible { statusItem.isVisible = isVisible }
    }

    // MARK: 操作

    /// 菜单、快捷键和各个窗口的操作都到这里。
    func perform(_ action: ShortcutAction) {
        switch action {
        case .toggleDesktop: settings.value.showsDesktopLyrics.toggle()
        case .toggleMenuBar: settings.value.showsMenuBarLyrics.toggle()
        case .showLyrics: openLyrics()
        case .search: openSearch()
        case .tryAnother: controller.tryAnother()
        case .earlier: controller.offset += 0.1
        case .later: controller.offset -= 0.1
        case .writeToMusic:
            Task {
                do { try await controller.writeToMusic() } catch { NSAlert(error: error).runModal() }
            }
        }
    }

    private func stopAligning() {
        alignsNext = false
        overlay.isAligning = false
        alignBar?.close()
    }

    // MARK: 窗口

    private func openLyrics() {
        windows.show(.lyrics, size: CGSize(width: 380, height: 560)) {
            AppWindows.host(LyricsWindowView(controller: controller, settings: settings) { [weak self] in self?.perform($0) })
        }
        windows.setFloating(settings.value.isLyricsWindowPinned, .lyrics)
    }

    private func openSearch() {
        windows.show(.search, size: CGSize(width: 760, height: 500)) { AppWindows.host(SearchWindowView(controller: controller)) }
    }

    func openSettings() { windows.show(.settings) { SettingsTabs(settings: settings) } }

    func export() {
        guard let track = controller.track, let found = controller.found else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LyricsLibrary.fileName(for: track) + ".lrcx"
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try found.lyrics.lrcx(title: track.title, artist: track.artist).write(to: url, atomically: true, encoding: .utf8)
        } catch { NSAlert(error: error).runModal() }
    }

    /// 只在菜单栏的应用没有主菜单，不补上的话输入框里 ⌘C、⌘V 和窗口的 ⌘W 都不起作用。
    private static func editingMenu() -> NSMenu {
        let edit = NSMenu(title: String(localized: "编辑"))
        edit.addItem(withTitle: String(localized: "撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: String(localized: "重做"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: String(localized: "剪切"), action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "拷贝"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "粘贴"), action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: String(localized: "全选"), action: #selector(NSText.selectAll), keyEquivalent: "a")
        edit.addItem(withTitle: String(localized: "关闭窗口"), action: #selector(NSWindow.performClose), keyEquivalent: "w")
        let main = NSMenu()
        for submenu in [NSMenu(), edit] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }
}
