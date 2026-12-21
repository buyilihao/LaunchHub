import AppKit
import Combine
import SwiftUI

@main struct AppearanceControlsChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        _ = NSApplication.shared
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let store = Store(stateURL: root.appendingPathComponent("appearance.json"))
        store.layout.iconSize = 100
        store.settings = true
        store.save()
        let original = try Data(contentsOf: store.stateURL)
        let window = NSWindow(contentRect: CGRect(x: 50, y: 50, width: 400, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: AppearanceSlider(store: store, field: .iconSize).padding(30))
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        func elements(_ object: AnyObject) -> [AnyObject] {
            [object] + (object.accessibilityChildren?() ?? []).flatMap { elements($0 as AnyObject) }
        }
        guard let slider = elements(window.contentView!).first(where: { $0.accessibilityRole?() == .slider }),
              let screenFrame = slider.accessibilityFrame?(), !screenFrame.isEmpty else {
            throw LayoutError.invalid("外观滑块未创建可访问节点")
        }
        var publications = 0
        let observation = store.$layout.dropFirst().sink { _ in publications += 1 }
        let frame = window.convertFromScreen(screenFrame)
        let start = CGPoint(x: frame.minX + 8 + (frame.width - 16) * 0.6, y: frame.midY)
        let destination = CGPoint(x: frame.maxX - 20, y: frame.midY)
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        // Route pointer input through the real hosted SwiftUI control. macOS may
        // implement Slider without an NSSlider subview, so use its AX geometry.
        window.sendEvent(event(.leftMouseDown, start))
        window.sendEvent(event(.leftMouseDragged, destination))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let duringDrag = (store.iconSize, publications, try Data(contentsOf: store.stateURL) == original)
        window.sendEvent(event(.leftMouseUp, destination))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try check(duringDrag.0 != 100 && duringDrag.1 == 0 && duringDrag.2, "拖动期间应实时预览且不发布布局、不写盘")
        try check(publications == 1 && store.layout.iconSize == store.iconSize, "松手时只提交最终值一次")
        let saved = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: store.stateURL))
        try check(saved.iconSize == store.iconSize, "松手后的值可重新读取")
        let previous = store.iconSize
        try check(slider.accessibilityPerformDecrement?() == true, "滑块应接受无障碍调整")
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try check(store.iconSize < previous && store.layout.iconSize == store.iconSize && publications == 2,
                  "不含鼠标追踪的原生控件操作也须保存")
        withExtendedLifetime(observation) {}
        let blocked = root.appendingPathComponent("blocked")
        try Data("occupied".utf8).write(to: blocked)
        let failure = Store(stateURL: blocked.appendingPathComponent("layout.json"))
        failure.layout.iconSize = 100
        failure.settings = true
        window.contentView = NSHostingView(rootView: SettingsView(store: failure))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try failure.previewAppearance(.iconSize, value: 120)
        failure.settings = false
        window.contentView = nil
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try check(failure.error != nil && failure.iconSize == 120 && failure.layout.iconSize == 100,
                  "关闭设置时保存失败仍须保留草稿并报告失败")
        print("PASS: native slider live preview without writes, one release commit, non-drag control changes and failed-dismissal draft retention")
    }
}
