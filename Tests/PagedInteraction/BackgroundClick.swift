import AppKit

extension PagedInteractionChecks {
    @MainActor static func backgroundAfterSettings(_ fixture: PagedInteractionFixture) throws {
        let store = fixture.store, window = fixture.window
        let original = store.layout
        var dismissals = 0
        store.dismiss = { dismissals += 1 }
        store.onAppearanceChanged = {
            window.styleMask = store.layout.fullscreen ? [.borderless] : [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
        }
        defer {
            store.dismiss = nil; store.onAppearanceChanged = nil
            store.layout = original; store.query = ""; store.openFolder = nil
            window.styleMask = [.titled]
        }
        @discardableResult func send(_ type: NSEvent.EventType, _ point: CGPoint, owner: InteractionSurface.Surface,
                                    forward: Bool = true) -> Bool {
            let event = NSEvent.mouseEvent(with: type, location: owner.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            let forwarded = owner.handle(event)
            if forward, let forwarded { window.sendEvent(forwarded) }
            return forwarded != nil
        }
        func click(_ point: CGPoint, owner: InteractionSurface.Surface) {
            send(.leftMouseDown, point, owner: owner); send(.leftMouseUp, point, owner: owner)
        }
        for fullscreen in [false, true] {
            for scrolling in [false, true] {
                store.layout.fullscreen = fullscreen; store.layout.scrolling = scrolling
                fixture.settle()
                store.settings = true; fixture.settle()
                guard let sheet = window.attachedSheet,
                      let done = fixture.elements(sheet.contentView!).first(where: { $0.accessibilityLabel?() == "完成" }) else {
                    throw LayoutError.invalid("设置未显示完成按钮")
                }
                try check(done.accessibilityPerformPress?() == true, "完成按钮应关闭设置")
                fixture.settle()
                try check(!store.settings && window.attachedSheet == nil, "完成后设置必须完全关闭")
                guard let owner = fixture.surface(window.contentView!), let config = owner.config,
                      let grid = config.gridBounds,
                      let icon = config.tiles.values.compactMap(\.regions.first).first(where: { grid.contains(CGPoint(x: grid.minX + 2, y: $0.midY)) }) else {
                    throw LayoutError.invalid("缺少空白点击测试区域")
                }
                try check(config.permitsGridInteraction, "设置关闭后网格应恢复交互")
                // Empty space beside an icon lies inside the nested hosting tree.
                let blank = CGPoint(x: grid.minX + 2, y: icon.midY)
                try check(grid.contains(blank) && config.isBackground(at: blank), "测试点必须位于图标及名称之外")
                let before = dismissals
                click(blank, owner: owner)
                fixture.settle()
                try check(dismissals == before + 1, "设置完成后单击网格空白必须恰好收起一次启动台")
                try check(!config.controlFrames.isEmpty, "搜索和分页控件必须发布保护区域")
                for frame in config.controlFrames where !frame.isEmpty {
                    let point = CGPoint(x: frame.midX, y: frame.midY)
                    try check(send(.leftMouseDown, point, owner: owner, forward: false) &&
                              send(.leftMouseUp, point, owner: owner, forward: false), "控件点击必须交给原生控件处理")
                }
                // Moving away and back is a drag, not a background click.
                send(.leftMouseDown, blank, owner: owner)
                send(.leftMouseDragged, CGPoint(x: blank.x + 20, y: blank.y), owner: owner)
                send(.leftMouseUp, blank, owner: owner)
                try check(dismissals == before + 1, "拖动及控件点击不能收起启动台")
            }
        }
        store.layout = original
        let folder = Folder(name: "点击检查", apps: Array(fixture.paths.prefix(2)))
        store.layout.folders = [folder]; store.layout.order = [folder.id] + Array(fixture.paths.dropFirst(2))
        store.activate(folder.id); fixture.settle()
        guard let owner = fixture.surface(window.contentView!), let panel = owner.config?.folderBounds else {
            throw LayoutError.invalid("缺少文件夹面板")
        }
        let before = dismissals
        let inside = CGPoint(x: panel.minX + 2, y: panel.midY)
        try check(owner.config?.isBackground(at: inside) == false, "文件夹内部空白不应关闭文件夹或启动台")
        click(inside, owner: owner); fixture.settle()
        try check(store.openFolder == folder.id && dismissals == before, "点击面板内部保留文件夹")
        click(CGPoint(x: 2, y: 2), owner: owner); fixture.settle()
        try check(store.openFolder == nil && dismissals == before, "点击文件夹外部只关闭文件夹")
        store.query = "no-matching-application"; fixture.settle()
        click(CGPoint(x: owner.bounds.midX, y: owner.bounds.midY), owner: owner)
        fixture.settle()
        try check(dismissals == before + 1, "没有搜索结果时点击空白仍应收起启动台")
        print("PASS: settings Done/background dismissal in window/fullscreen and paged/scrolling modes, control forwarding, drag cancellation, folder boundaries and empty search")
    }
}
