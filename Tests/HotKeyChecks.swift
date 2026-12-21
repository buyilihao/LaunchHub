import AppKit
@main struct HotKeyChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let first = HotKeyController(), second = HotKeyController(), probe = HotKeyController()
        let mods = KeyShortcut.command | KeyShortcut.control | KeyShortcut.option | KeyShortcut.shift
        let a = KeyShortcut(keyCode: 80, modifiers: mods, label: "F19")
        let b = KeyShortcut(keyCode: 90, modifiers: mods, label: "F20")
        try first.replace(with: a)
        try second.replace(with: b)
        do { try first.replace(with: b); fatalError("应检测到另一个注册占用的快捷键") } catch LayoutError.invalid { }
        do { try probe.replace(with: a); fatalError("更新失败后原快捷键必须仍有效") } catch LayoutError.invalid { }
        try first.replace(with: a) // Same shortcut is an idempotent operation.
        try second.replace(with: nil)
        try first.replace(with: b)
        try probe.replace(with: a) // Previous shortcut is released after successful replacement.
        try first.replace(with: nil); try probe.replace(with: nil)
        print("PASS: real Carbon registration, collision rejection, original binding preservation, successful replacement/release")
    }
}
