import AppKit
import SwiftUI

/// One real hosted tree shared by scenarios; the entry point always closes its window.
@MainActor final class PagedInteractionFixture {
    let store: Store
    let paths: [String]
    let window: NSWindow

    init(root: URL) {
        _ = NSApplication.shared
        // SwiftUI only materializes its accessibility tree when a client needs it.
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let store = Store(stateURL: root.appendingPathComponent("layout.json"))
        store.layout.columns = 3; store.layout.rows = 2; store.layout.fullscreen = false; store.layout.sort = "custom"
        let paths = (0..<18).map { "/Applications/PageFixture\($0).app" }
        store.layout.order = paths
        store.apps = Dictionary(uniqueKeysWithValues: paths.map { ($0, Application(id: $0, name: URL(fileURLWithPath: $0).lastPathComponent, icon: NSImage(size: NSSize(width: 64, height: 64)), searchText: $0)) })
        store.presented = true
        let window = NSWindow(contentRect: NSRect(x: 20, y: 20, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: LauncherView(store: store))
        self.store = store; self.paths = paths; self.window = window
        window.makeKeyAndOrderFront(nil)
    }
    func close() { window.orderOut(nil) }
    func check(_ value: Bool, _ message: String) throws { try PagedInteractionChecks.check(value, message) }
    func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.7)) }
    func surface(_ view: NSView) -> InteractionSurface.Surface? {
        if let found = view as? InteractionSurface.Surface { return found }
        return view.subviews.lazy.compactMap { self.surface($0) }.first
    }
    func motionHosts(_ view: NSView) -> [NSView] {
        let own: [NSView] = (view as? LayerMotionView).map { [$0.host] } ?? []
        return own + view.subviews.flatMap(motionHosts)
    }
    // SwiftUI virtual nodes expose these ObjC selectors without declaring
    // conformance to NSAccessibilityProtocol, unlike AppKit controls.
    func elements(_ object: AnyObject) -> [AnyObject] {
        [object] + (object.accessibilityChildren?() ?? []).flatMap { self.elements($0 as AnyObject) }
    }
    func frame(label: String) throws -> CGRect {
        guard let element = elements(window.contentView!).first(where: { $0.accessibilityLabel?() == label }),
              let rect = element.accessibilityFrame?(), !rect.isEmpty else {
            throw LayoutError.invalid("缺少原生交互节点：\(label)")
        }
        return rect
    }
    func verifyPage(_ page: Int) throws {
        store.page = page; settle()
        guard let owner = surface(window.contentView!), let config = owner.config else {
            throw LayoutError.invalid("缺少网格交互视图")
        }
        try check(config.permitsGridInteraction, "第 \(page + 1) 页动画结束后应恢复交互：identity=\(config.identity), settled=\(String(describing: config.gate.settledIdentity)), container=\(config.gate.containerReady), presentation=\(config.gate.presentationReady)")
        try check(Set(config.tiles.keys) == Set(store.currentItems), "点击区域只包含当前页")
        for id in store.currentItems {
            guard let icon = config.tiles[id]?.regions.first else { throw LayoutError.invalid("缺少图标区域：\(id)") }
            let screenIcon = window.convertToScreen(owner.convert(icon, to: nil))
            let native = try frame(label: store.name(id))
            try check(native.contains(CGPoint(x: screenIcon.midX, y: screenIcon.midY)), "第 \(page + 1) 页 \(store.name(id)) 的原生命中区域未随图标翻页：\(native)，图标：\(screenIcon)")
            for host in motionHosts(window.contentView!) where elements(host).contains(where: { $0.accessibilityLabel?() == store.name(id) }) {
                let point = host.convert(window.convertPoint(fromScreen: CGPoint(x: screenIcon.midX, y: screenIcon.midY)), from: nil)
                try check(host.bounds.contains(point), "当前页图标必须位于每一层承载视图的可绘制范围内，不能只移动点击区域")
            }
        }
        guard let id = store.currentItems.first(where: { store.apps[$0] != nil }) else {
            throw LayoutError.invalid("点击及卸载角标验证需要当前页包含应用")
        }
        let icon = config.tiles[id]!.regions[0]
        let point = owner.convert(CGPoint(x: icon.midX, y: icon.midY), to: nil)
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw LayoutError.invalid("无法创建选中测试事件") }
            try check(owner.handle(event) == nil, "图标点击由网格处理")
        }
        try check(store.selection == [id], "翻页后 Command 点击应选中当前应用")
        store.selection = []
        try check(store.beginLongPressUninstall(), "当前页可进入卸载模式")
        settle()
        guard let badge = owner.config?.uninstallFrames[id] else { throw LayoutError.invalid("缺少卸载按钮区域") }
        let screenBadge = window.convertToScreen(owner.convert(badge, to: nil))
        let nativeBadge = try frame(label: "卸载“\(store.name(id))”")
        try check(nativeBadge.contains(CGPoint(x: screenBadge.midX, y: screenBadge.midY)), "卸载按钮的原生命中区域应位于当前页图标角标")
        store.endUninstallMode(); settle()
    }
}
