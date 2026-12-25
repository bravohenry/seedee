import LyricsOverlay
import ServiceManagement
import SwiftUI

/// 系统标准的设置窗口：标签在工具栏里，窗口高度跟着当前标签的内容走。
final class SettingsTabs: NSTabViewController {
    init(settings: SettingsStore) {
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        // 图标都是线条轮廓里放一个内容，高度一样，摆在一起才像一套。
        add("外观", "paintpalette", AppearanceSettings(settings: settings))
        add("歌词", "quote.bubble", LyricsSettings(settings: settings))
        add("播放器", "play.circle", PlayerSettings(settings: settings))
        add("快捷键", "command.circle", ShortcutSettings(settings: settings))
    }

    required init?(coder: NSCoder) { fatalError("不从 nib 加载") }

    private func add(_ title: LocalizedStringResource, _ symbol: String, _ view: some View) {
        let page = NSHostingController(rootView: view.formStyle(.grouped).frame(width: 500).fixedSize(horizontal: false, vertical: true))
        page.sizingOptions = .preferredContentSize
        page.title = String(localized: title)
        let item = NSTabViewItem(viewController: page)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        addTabViewItem(item)
    }
}

private struct AppearanceSettings: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Picker("显示模式", selection: $settings.value.overlay.mode) {
                    ForEach(LyricsMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if mode == .classic {
                    Toggle("竖排", isOn: $settings.value.overlay.isVertical)
                    Toggle("只显示一行", isOn: $settings.value.overlay.isSingleLine)
                    Toggle("去掉底板，给字描边", isOn: $settings.value.overlay.isBare)
                }
            }
            Section {
                Picker("字体", selection: $settings.value.overlay.fontName) {
                    ForEach(Self.fonts, id: \.name) { Text($0.title).tag($0.name) }
                }
                Picker("中日文字体", selection: $settings.value.overlay.fallbackFontName) {
                    Text("系统默认").tag("")
                    ForEach(Self.fonts.filter(\.hasIdeographs), id: \.name) { Text($0.title).tag($0.name) }
                }
                LabeledContent("字号") {
                    // 用 step 的话会画出四十多个刻度，所以在这里取整。
                    Slider(value: Binding { settings.value.overlay.fontSize } set: { settings.value.overlay.fontSize = $0.rounded() }, in: 14...60)
                    Text(verbatim: "\(Int(settings.value.overlay.fontSize))").monospacedDigit().frame(width: 24, alignment: .trailing)
                }
                Toggle(isOn: $settings.value.overlay.followsArtwork) {
                    Text("颜色跟随专辑封面")
                    Text("唱过的字和光晕用封面的颜色。封面是黑白的，或者找不到封面时，用下面选的颜色。")
                }
                ColorPicker("没唱的字", selection: color(\.textColor), supportsOpacity: false)
                ColorPicker("唱过的字", selection: color(\.sungColor), supportsOpacity: false)
                ColorPicker("光晕", selection: color(\.glowColor))
                // 跑马灯总是黑玻璃，列表总有底板。
                ColorPicker("底板", selection: color(\.plateColor))
                    .disabled(mode == .ticker || (mode == .classic && settings.value.overlay.isBare))
            }
            Section {
                Toggle(mode == .classic ? "第二行优先显示翻译" : "显示翻译", isOn: $settings.value.overlay.prefersTranslation)
                    .disabled(mode == .classic && settings.value.overlay.isSingleLine)
                Toggle("给日文汉字注音", isOn: $settings.value.overlay.showsFurigana)
            }
            Section("自动隐藏") {
                // 列表要能随时点，所以一直在。
                Toggle("暂停时", isOn: $settings.value.overlay.hidesWhenPaused).disabled(mode == .list)
                Toggle("鼠标经过时", isOn: $settings.value.overlay.hidesUnderMouse).disabled(mode == .list)
                Toggle("在截屏和录屏中", isOn: $settings.value.overlay.isHiddenFromCapture)
            }
            Button("恢复默认外观") { settings.value.overlay = OverlayStyle() }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var mode: LyricsMode { settings.value.overlay.mode }

    /// 每个字体家族取一个常规字重。
    private static let fonts: [(name: String, title: String, hasIdeographs: Bool)] = NSFontManager.shared.availableFontFamilies.compactMap { family in
        guard let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 12) else { return nil }
        return (font.fontName, NSFontManager.shared.localizedName(forFamily: family, face: nil), font.coveredCharacterSet.contains("天"))
    }

    private func color(_ path: WritableKeyPath<OverlayStyle, StyleColor>) -> Binding<Color> {
        Binding {
            Color(nsColor: settings.value.overlay[keyPath: path].nsColor)
        } set: {
            guard let color = NSColor($0).usingColorSpace(.sRGB) else { return }
            settings.value.overlay[keyPath: path] = StyleColor(
                red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alphaComponent)
        }
    }
}

private struct LyricsSettings: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                Picker("中文", selection: $settings.value.chinese) {
                    Text("保持原样").tag(Settings.Chinese.original)
                    Text("转为简体").tag(Settings.Chinese.simplified)
                    Text("转为繁体").tag(Settings.Chinese.traditional)
                }
                Stepper(value: $settings.value.globalOffset, step: 0.1, format: .number.precision(.fractionLength(0...2))) {
                    Text("所有歌曲的偏移（秒）")
                    Text("正数提前，负数延后。蓝牙耳机声音有延迟时，填负数。")
                }
            }
            Section {
                Toggle("隐藏作词、作曲等制作信息", isOn: $settings.value.hidesCredits)
            }
            if settings.value.hidesCredits {
                Section {
                    // 多行的 TextField 按回车是提交，不是换行。
                    TextEditor(text: rules).font(.body).frame(height: 64)
                        .accessibilityLabel("隐藏包含以下文字的歌词行")
                } header: {
                    Text("隐藏包含以下文字的歌词行")
                } footer: {
                    Text("每行一条。以 / 开头的按正则表达式处理。")
                }
            }
            Section {
                LabeledContent {
                    if !settings.value.lyricsFolder.isEmpty { Button("还原") { settings.value.lyricsFolder = "" } }
                    Button("更改…", action: chooseFolder)
                } label: {
                    Text("歌词文件夹")
                    Text((settings.value.userDirectory.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                }
                LabeledContent {
                    Button("在访达中打开") { NSWorkspace.shared.open(settings.value.userDirectory) }
                } label: {
                    Text("使用自己的歌词")
                    Text("放进“歌名 - 歌手.lrc”、.lrcx 或 .ttml，会优先于联网结果。LyricsX 存下的歌词可以直接用。")
                }
            }
        }
    }

    private var rules: Binding<String> {
        Binding { settings.value.filterRules.joined(separator: "\n") } set: {
            settings.value.filterRules = $0.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { settings.value.lyricsFolder = url.path(percentEncoded: false) }
    }
}

private struct PlayerSettings: View {
    @Bindable var settings: SettingsStore
    @State private var startsAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Picker("跟随", selection: $settings.value.player) {
                    Text("正在播放的任何应用").tag("")
                    ForEach(Players.installed, id: \.id) { Text($0.name).tag($0.id) }
                }
            }
            Section {
                Toggle("登录时启动", isOn: $startsAtLogin)
                    .onChange(of: startsAtLogin) { _, isOn in setStartsAtLogin(isOn) }
                Toggle(isOn: $settings.value.hidesWithoutPlayer) {
                    Text("没有播放器运行时收起菜单栏图标")
                    Text("收起后，再次打开 Seedee 可以进入主界面。")
                }
            }
            Section("主界面") {
                Toggle("操作音效", isOn: $settings.value.playsSounds)
                LabeledContent("音量") {
                    Slider(value: Binding { settings.value.soundVolume } set: { settings.value.soundVolume = $0.rounded() }, in: 0...100)
                        .disabled(!settings.value.playsSounds)
                    Text(verbatim: "\(Int(settings.value.soundVolume))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                }
            }
            Section("Apple Music") {
                Toggle("读取同一文件夹里的同名歌词", isOn: $settings.value.readsLyricsBesideAudio)
                Toggle("找到歌词后自动写入歌曲", isOn: $settings.value.writesToMusic)
                Toggle("写入时包含翻译", isOn: $settings.value.writesTranslationToMusic)
            }
        }
        .alert("无法更改登录时启动", isPresented: Binding { loginError != nil } set: { if !$0 { loginError = nil } }) {
            Button("好") {}
        } message: {
            Text(loginError ?? "")
        }
    }

    private func setStartsAtLogin(_ isOn: Bool) {
        guard isOn != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = error.localizedDescription
            startsAtLogin = !isOn
        }
    }
}

private struct ShortcutSettings: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    LabeledContent(action.title) { ShortcutField(shortcut: $settings.value.shortcuts[action]) }
                }
            } footer: {
                Text("在任何应用里都有效。点一下再按组合键，按 ⌫ 清除。")
            }
        }
    }
}

private struct ShortcutField: View {
    @Binding var shortcut: Shortcut?
    @State private var monitor: Any?

    var body: some View {
        Button(monitor != nil ? String(localized: "按下组合键…") : shortcut?.title ?? String(localized: "未设置")) { monitor == nil ? record() : stop() }
            .onDisappear(perform: stop)
    }

    private func record() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch event.keyCode {
            case 53: stop() // Esc
            case 51 where event.modifierFlags.isDisjoint(with: [.command, .control, .option]):
                shortcut = nil
                stop()
            default:
                guard let recorded = Shortcut(event) else { return nil }
                shortcut = recorded
                stop()
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

enum Players {
    static let known = [
        MusicApp.bundleID, "com.spotify.client", "com.netease.163music", "com.tencent.QQMusicMac", "com.kugou.mac.Music",
        "com.coppertino.Vox", "com.swinsian.Swinsian", "com.audirvana.Audirvana-Studio", "com.audirvana.Audirvana",
        "com.audirvana.Audirvana-Plus", "com.tidal.desktop", "com.colliderli.iina", "com.wenyu.kwplayermac",
        "com.soda.music", "com.foobar2000.mac", "tv.plex.plexamp", "org.cogx.cog", "com.github.th-ch.youtube-music",
        "com.kkbox.electron-app", "cn.toside.music.desktop",
    ]

    @MainActor static var installed: [(id: String, name: String)] {
        known.compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
                (id, FileManager.default.displayName(atPath: $0.path(percentEncoded: false)).replacing(".app", with: ""))
            }
        }
    }

    @MainActor static func isRunning(_ player: String) -> Bool {
        let wanted = player.isEmpty ? known : [player]
        return NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier.map(wanted.contains) ?? false }
    }
}
