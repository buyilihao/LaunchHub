// 全局快捷键注册控制器与键盘事件解析器：通过 Carbon RegisterEventHotKey 替换系统热键，并将 NSEvent 转为 KeyShortcut。

import AppKit
import Carbon

/// 管理 Carbon 全局热键句柄生命周期：先注册新热键再注销旧热键，确保新键被占用时原快捷键保持可用。
@MainActor final class HotKeyController {
    private var reference: EventHotKeyRef?
    private var current: KeyShortcut?
    private var nextID: UInt32 = 1
    /// 原子替换当前注册的全局快捷键；传入 nil 表示注销现有热键。
    func replace(with shortcut: KeyShortcut?) throws {
        if shortcut?.keyCode == current?.keyCode, shortcut?.modifiers == current?.modifiers { return }
        if let shortcut { _ = try shortcut.validated() }
        var replacement: EventHotKeyRef?
        if let shortcut {
            // signature 0x42324C50 对应四字符标识 "B2LP"，每次注册使用递增 id 以区分新旧句柄。
            let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: 0x42324C50, id: nextID), GetApplicationEventTarget(), 0, &replacement)
            guard status == noErr else { throw LayoutError.invalid("无法注册 \(shortcut.display)（系统错误 \(status)），可能已被系统或其他应用占用。原快捷键保持不变。") }
            nextID &+= 1
        }
        if let reference {
            let status = UnregisterEventHotKey(reference)
            if status != noErr {
                let cleanup = replacement.map { UnregisterEventHotKey($0) } ?? noErr
                throw LayoutError.invalid("注销旧快捷键失败（\(status)）；新快捷键清理状态：\(cleanup)。")
            }
        }
        reference = replacement; current = shortcut
    }
}

/// 将 AppKit 键盘事件解析并校验为可持久化的 KeyShortcut。
struct ShortcutEvent {
    static func capture(_ event: NSEvent) throws -> KeyShortcut {
        let flags = event.modifierFlags
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= KeyShortcut.command }
        if flags.contains(.option) { modifiers |= KeyShortcut.option }
        if flags.contains(.control) { modifiers |= KeyShortcut.control }
        if flags.contains(.shift) { modifiers |= KeyShortcut.shift }
        let code = UInt32(event.keyCode)
        let special: [UInt32: String] = [36: "↩", 48: "⇥", 49: "空格", 51: "⌫", 53: "⎋", 71: "Clear", 76: "⌤", 114: "Help", 115: "↖", 116: "⇞", 117: "⌦", 119: "↘", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        guard let label = KeyShortcut.functionKeys[code] ?? special[code] ?? event.charactersIgnoringModifiers?.uppercased(), !label.isEmpty else { throw LayoutError.invalid("无法识别该按键，请选择其他组合。") }
        return try KeyShortcut(keyCode: code, modifiers: modifiers, label: label).validated()
    }
}
