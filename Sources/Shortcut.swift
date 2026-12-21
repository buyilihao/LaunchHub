// 快捷键持久化模型与合法性校验：定义 Carbon 修饰键掩码、功能键名称表及 Layout 预设快捷键映射。

import Foundation

/// 持久化快捷键定义；修饰键位掩码与 Carbon EventHotKey（cmdKey/shiftKey/optionKey/controlKey）一致。
struct KeyShortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var label: String
    static let command: UInt32 = 1 << 8
    static let shift: UInt32 = 1 << 9
    static let option: UInt32 = 1 << 11
    static let control: UInt32 = 1 << 12
    static let functionKeys: [UInt32: String] = [122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20"]
    /// 校验键码范围（排除 54...63 独立修饰键）、合法修饰键位及标签，要求普通按键必须组合 ⌘/⌥/⌃。
    func validated() throws -> KeyShortcut {
        let allowed = Self.command | Self.shift | Self.option | Self.control
        guard keyCode <= 127, !(54...63).contains(keyCode), modifiers & ~allowed == 0,
              !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, label.count <= 40 else { throw LayoutError.invalid("快捷键数据无效") }
        guard modifiers & (Self.command | Self.option | Self.control) != 0 || Self.functionKeys[keyCode] != nil else { throw LayoutError.invalid("请搭配 ⌘、⌥ 或 ⌃，或使用功能键，避免占用普通输入。") }
        return self
    }
    var display: String {
        [(Self.control, "⌃"), (Self.option, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘")].filter { modifiers & $0.0 != 0 }.map(\.1).joined() + label
    }
}
extension Layout {
    /// 将配置中的快捷键模式（预设或自定义）解析为可注册的 KeyShortcut。
    var resolvedShortcut: KeyShortcut? {
        switch shortcut {
        case "optionSpace": return KeyShortcut(keyCode: 49, modifiers: KeyShortcut.option, label: "空格")
        case "controlSpace": return KeyShortcut(keyCode: 49, modifiers: KeyShortcut.control, label: "空格")
        case "f4": return KeyShortcut(keyCode: 118, modifiers: 0, label: "F4")
        case "custom": return customShortcut
        default: return nil // validated() 会在使用前拒绝未知模式。
        }
    }
    var menuBarVisible: Bool { showMenuBarIcon }
}
