import AppKit
import SwiftUI

/// 设置、搜索和歌词窗口。窗口、工具栏和侧边栏都由系统提供，玻璃等材质随系统版本自动变化。
@MainActor
final class AppWindows {
    enum ID: String { case lyrics, search, settings }

    private var windows: [ID: NSWindow] = [:]

    /// SwiftUI 里写的标题、工具栏和搜索框，交给所在的窗口显示。
    static func host(_ view: some View) -> NSViewController {
        let controller = NSHostingController(rootView: view)
        controller.sceneBridgingOptions = .all
        return controller
    }

    static func makeWindow(_ id: ID, size: CGSize?, _ content: NSViewController) -> NSWindow {
        // 内容延伸到工具栏下面，侧边栏才能通到窗口顶。
        let style: NSWindow.StyleMask = id == .settings
            ? [.titled, .closable] : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // 先建窗口再放内容。用 NSWindow(contentViewController:) 会丢掉 SwiftUI 的初始标题和侧边栏开关。
        let window = NSWindow(contentRect: .zero, styleMask: style, backing: .buffered, defer: false)
        window.contentViewController = content
        window.isReleasedWhenClosed = false
        if id == .settings {
            window.toolbarStyle = .preference
            // 标题跟着当前标签变。
            window.bind(.title, to: content, withKeyPath: "title")
        }
        if let size { window.setContentSize(size) }
        return window
    }

    /// 关掉的窗口整个丢弃，不在后台继续刷新。
    func show(_ id: ID, size: CGSize? = nil, _ content: () -> NSViewController) {
        if windows[id] == nil {
            let window = Self.makeWindow(id, size: size, content())
            window.center()
            window.setFrameAutosaveName(id.rawValue)
            windows[id] = window
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.windows[id] = nil }
            }
        }
        windows[id]?.deminiaturize(nil)
        windows[id]?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func setFloating(_ isFloating: Bool, _ id: ID) { windows[id]?.level = isFloating ? .floating : .normal }
}
