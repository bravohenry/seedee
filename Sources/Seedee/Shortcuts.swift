import AppKit
import Carbon.HIToolbox

enum ShortcutAction: String, Codable, CaseIterable, CodingKeyRepresentable {
    case toggleDesktop, toggleMenuBar, showLyrics, search, tryAnother, earlier, later, writeToMusic

    var title: String {
        let title: LocalizedStringResource = switch self {
        case .toggleDesktop: "显示或隐藏桌面歌词"
        case .toggleMenuBar: "显示或隐藏菜单栏歌词"
        case .showLyrics: "打开歌词窗口"
        case .search: "打开搜索窗口"
        case .tryAnother: "换一份歌词"
        case .earlier: "歌词提前 0.1 秒"
        case .later: "歌词延后 0.1 秒"
        case .writeToMusic: "把歌词写入 Apple Music"
        }
        return String(localized: title)
    }
}

struct Shortcut: Codable, Hashable {
    var keyCode: UInt32
    /// Carbon 的修饰键掩码。
    var modifiers: UInt32
    /// 录制时按键上的字符，只用来显示。
    var key: String

    /// 至少要有 ⌘、⌃、⌥ 之一，否则会抢走正常打字。功能键除外。
    init?(_ event: NSEvent) {
        let names: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→",
            kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
            kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        let flags = event.modifierFlags
        let name = names[Int(event.keyCode)] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
        guard !name.isEmpty, !flags.isDisjoint(with: [.command, .control, .option]) || name.hasPrefix("F") && name.count > 1 else { return nil }
        keyCode = UInt32(event.keyCode)
        key = name
        modifiers = [(NSEvent.ModifierFlags.command, cmdKey), (.control, controlKey), (.option, optionKey), (.shift, shiftKey)]
            .reduce(0) { flags.contains($1.0) ? $0 | UInt32($1.1) : $0 }
    }

    var title: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + (key == "Space" ? String(localized: "空格") : key)
    }
}

/// 全局快捷键。Carbon 的这组接口不需要"辅助功能"权限，也只收到登记过的按键。
@MainActor
final class HotKeys {
    private var registered: [EventHotKeyRef] = []
    private var actions: [ShortcutAction] = []
    private let perform: (ShortcutAction) -> Void

    init(perform: @escaping (ShortcutAction) -> Void) {
        self.perform = perform
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &id)
            let (address, index) = (UInt(bitPattern: context), Int(id.id))
            MainActor.assumeIsolated {
                guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                let keys = Unmanaged<HotKeys>.fromOpaque(pointer).takeUnretainedValue()
                if keys.actions.indices.contains(index) { keys.perform(keys.actions[index]) }
            }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func register(_ shortcuts: [ShortcutAction: Shortcut]) {
        registered.forEach { UnregisterEventHotKey($0) }
        registered = []
        actions = ShortcutAction.allCases.filter { shortcuts[$0] != nil }
        for (index, action) in actions.enumerated() {
            let shortcut = shortcuts[action]!
            var reference: EventHotKeyRef?
            RegisterEventHotKey(
                shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: 0x4F4E_454C, id: UInt32(index)),
                GetEventDispatcherTarget(), 0, &reference)
            if let reference { registered.append(reference) }
        }
    }
}
