import AppKit
import LyricsOverlay

/// 右键点菜单栏图标出来的菜单，全部功能都在里面。
extension SeedeeApp: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let track = controller.track
        menu.addItem(info(track.map { "\($0.title) · \($0.artist)" } ?? String(localized: "没有正在播放的歌曲")))
        if let detail = controller.statusText { menu.addItem(info(detail)) }
        menu.addItem(.separator())

        menu.addItem(item("桌面歌词", isOn: settings.value.showsDesktopLyrics) { $0.perform(.toggleDesktop) })
        menu.addItem(item("菜单栏歌词", isOn: settings.value.showsMenuBarLyrics) { $0.perform(.toggleMenuBar) })
        menu.addItem(item("歌词窗口") { $0.perform(.showLyrics) })
        menu.addItem(item("移动桌面歌词", isOn: overlay.isMovable) { $0.overlay.isMovable.toggle() })
        menu.addItem(submenu("显示模式", LyricsMode.allCases.map { mode in
            item(mode.title, isOn: settings.value.overlay.mode == mode) { $0.settings.value.overlay.mode = mode }
        }))

        if track != nil {
            menu.addItem(.separator())
            if controller.found != nil { menu.addItem(item("歌词不对，换一份") { $0.perform(.tryAnother) }) }
            menu.addItem(item("搜索歌词…") { $0.perform(.search) })
            menu.addItem(submenu("这首歌的偏移：\(controller.offset, specifier: "%+.2f") 秒", [
                item("提前 0.1 秒") { $0.perform(.earlier) },
                item("延后 0.1 秒") { $0.perform(.later) },
                item("归零") { $0.controller.offset = 0 },
            ]))
            var more = [item("清除选择并重新查找") { $0.controller.reset() }]
            if controller.status != .hidden {
                more.append(item("这首歌不显示歌词") { $0.controller.hideTrack() })
                if track?.album.isEmpty == false { more.append(item("这张专辑不显示歌词") { $0.controller.hideAlbum() }) }
            }
            if controller.found != nil { more.append(item("导出歌词…") { $0.export() }) }
            if controller.canWriteToMusic { more.append(item("写入 Apple Music") { $0.perform(.writeToMusic) }) }
            menu.addItem(submenu("更多", more))
        }

        menu.addItem(.separator())
        let settingsItem = item("设置…") { $0.openSettings() }
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        if let updates { menu.addItem(updates.menuItem) }
        menu.addItem(NSMenuItem(title: String(localized: "退出 Seedee"), action: #selector(NSApplication.terminate), keyEquivalent: "q"))
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func item(_ title: LocalizedStringResource, isOn: Bool = false, _ action: @escaping @MainActor (SeedeeApp) -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: title), action: #selector(run), keyEquivalent: "")
        item.target = self
        item.state = isOn ? .on : .off
        item.representedObject = action
        return item
    }

    private func submenu(_ title: LocalizedStringResource, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: title), action: nil, keyEquivalent: "")
        item.submenu = NSMenu()
        item.submenu?.items = items
        return item
    }

    @objc private func run(_ sender: NSMenuItem) {
        (sender.representedObject as? @MainActor (SeedeeApp) -> Void)?(self)
    }
}
