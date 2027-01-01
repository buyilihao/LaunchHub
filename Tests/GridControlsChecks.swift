import AppKit
import Combine
import SwiftUI

@main struct GridControlsChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let store = Store(stateURL: root.appendingPathComponent("grid-controls.json"))
        let fixturePaths = (0..<100).map { "/Applications/GridPage\($0).app" }
        store.layout.order = fixturePaths
        store.apps = Dictionary(uniqueKeysWithValues: fixturePaths.map {
            ($0, Application(id: $0, name: $0, icon: NSImage(), searchText: $0))
        })
        store.settings = true
        store.page = 2
        store.save()

        let window = NSWindow(contentRect: CGRect(x: 50, y: 50, width: 600, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: SettingsView(store: store))
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        func elements(_ object: AnyObject) -> [AnyObject] {
            [object] + (object.accessibilityChildren?() ?? []).flatMap { elements($0 as AnyObject) }
        }
        func button(named label: String) throws -> AnyObject {
            let nodes = elements(window.contentView!)
            guard let match = nodes.first(where: {
                let role = $0.accessibilityRole?()
                let axLabel = $0.accessibilityLabel?()
                let axTitle = $0.accessibilityTitle?()
                return role == .button && (axLabel == label || axTitle == label)
            }) else {
                let summary = nodes.compactMap { node -> String? in
                    guard node.accessibilityRole?() == .button else { return nil }
                    return "label=\(node.accessibilityLabel?() ?? "nil") title=\(node.accessibilityTitle?() ?? "nil")"
                }.joined(separator: "; ")
                throw LayoutError.invalid("未找到设置按钮：\(label)（已有按钮：\(summary)）")
            }
            return match
        }
        func press(_ label: String) throws {
            let target = try button(named: label)
            guard target.accessibilityPerformPress?() == true else {
                throw LayoutError.invalid("按钮无法触发点击：\(label)")
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        var publications = 0
        let observation = store.$layout.dropFirst().sink { _ in publications += 1 }
        defer { withExtendedLifetime(observation) {} }

        try press("增加每行数量")
        try check(store.layout.columns == 8 && store.layout.rows == 5 && publications == 1 && store.page == 2, "点击增加每行数量应递增至 8 并保留当前页")
        try press("减少每行数量")
        try check(store.layout.columns == 7 && publications == 2 && store.page == 2, "点击减少每行数量应递减回 7 并保留当前页")

        try press("增加每页行数")
        try check(store.layout.rows == 6 && publications == 3 && store.page == 2, "点击增加每页行数应递增至 6 并保留当前页")
        try press("减少每页行数")
        try check(store.layout.rows == 5 && publications == 4 && store.page == 2, "点击减少每页行数应递减回 5 并保留当前页")

        let persisted = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: store.stateURL))
        try check(persisted.columns == 7 && persisted.rows == 5, "步进器修改应已落盘")
        let presetButtons = elements(window.contentView!).compactMap { node -> String? in
            guard node.accessibilityRole?() == .button else { return nil }
            let label = node.accessibilityLabel?() ?? ""
            let title = node.accessibilityTitle?() ?? ""
            return label.contains("网格预设") || title.contains("网格预设") ? label + title : nil
        }
        try check(presetButtons.isEmpty, "设置页不应再展示与步进器重复的网格预设")

        store.change { $0.columns = 3; $0.rows = 2 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try check(button(named: "减少每行数量").isAccessibilityEnabled?() == false, "每行数量达到下限 3 时减少按钮应禁用")
        try check(button(named: "减少每页行数").isAccessibilityEnabled?() == false, "每页行数达到下限 2 时减少按钮应禁用")

        store.change { $0.columns = 12; $0.rows = 8 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try check(button(named: "增加每行数量").isAccessibilityEnabled?() == false, "每行数量达到上限 12 时增加按钮应禁用")
        try check(button(named: "增加每页行数").isAccessibilityEnabled?() == false, "每页行数达到上限 8 时增加按钮应禁用")

        print("PASS: horizontal grid stepper buttons, bounds disabling, persistence, and no duplicate grid presets")
    }
}
