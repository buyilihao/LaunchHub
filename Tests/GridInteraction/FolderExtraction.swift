import AppKit
import Combine
import SwiftUI

extension GridInteractionChecks {
    @MainActor static func folderExtraction(paths: [String], apps: [String: Application]) throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("folder-extraction.json")
        let store = Store(stateURL: url)
        var folder = Folder(name: "拖出检查", apps: Array(paths.prefix(6)))
        folder.pageStarts = [paths[3]]
        var original = Layout()
        original.columns = 3; original.rows = 2; original.sort = "custom"
        original.folders = [folder]
        original.order = Array(paths[6...9]) + [folder.id] + Array(paths[10...11])
        original.pageStarts = [folder.id]
        store.apps = apps; store.presented = true
        let gate = GridInteractionGate()
        _ = gate.completePresentation(gate.beginPresentation(true), visible: true)
        let surface = InteractionSurface.Surface(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
        func configure() {
            let identity = GridInteractionIdentity(store: store)
            _ = gate.completePage(gate.beginPage(identity), identity: identity)
            let target = store.openFolder == nil ? paths[10] : paths[1]
            surface.config = InteractionSurface(store: store,
                tiles: [target: TileHitArea(bounds: CGRect(x: 160, y: 160, width: 80, height: 80), iconSize: 80)],
                cells: [target: CGRect(x: 150, y: 150, width: 100, height: 100)],
                pageFrames: [1: CGRect(x: 300, y: 440, width: 20, height: 32)], uninstallFrames: [:], pageCount: 2,
                identity: identity, gate: gate, gridBounds: CGRect(x: 50, y: 150, width: 400, height: 200),
                folderBounds: store.openFolder == nil ? nil : CGRect(x: 50, y: 150, width: 400, height: 200), onMarquee: { _ in })
        }
        func begin(_ moving: [String]) throws {
            surface.reset(); store.cancelDrag(); store.layout = original; store.openFolder = nil; store.page = 1
            store.activate(folder.id); configure()
            store.selection = Set(moving)
            try check(store.beginDrag(moving[0]), "文件夹内开始拖动")
            surface.origin = CGPoint(x: 100, y: 200); surface.source = moving[0]
            surface.sourceIdentity = GridInteractionIdentity(store: store); surface.moved = true
        }
        try begin([paths[0]])
        let before = store.layout
        try check(!surface.updateDestination(CGPoint(x: 100, y: 220)) && store.openFolder == folder.id, "文件夹内部空白不会触发拖出")
        try check(surface.updateDestination(CGPoint(x: 310, y: 450)) && store.openFolder == folder.id, "文件夹圆点在面板外但仍用于文件夹内跨页")
        store.cancelPageTurn()
        try check(surface.updateDestination(CGPoint(x: 100, y: 80)) && store.openFolder == nil && store.page == 1, "越过面板边缘收起文件夹并返回原根页面")
        try check(store.layout == before && store.dragging == [paths[0]], "收起期间保持拖动，松手前不提交移动")
        surface.finishPointer(at: CGPoint(x: 100, y: 80), modifiers: [])
        let expected = try before.applyingDrop([paths[0]], intent: .after(folder.id, nil))
        try check(store.layout == expected && store.dragging.isEmpty, "收起动画期间快速释放仍移回主页面，不能按旧坐标取消")
        try check(try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url)) == expected, "拖出结果持久化")

        try begin([paths[0]])
        _ = surface.updateDestination(CGPoint(x: 100, y: 80))
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
        _ = surface.handle(escape)
        try check(store.layout == original && store.dragging.isEmpty && surface.exitedFolder == nil, "拖出后 Escape 取消不改变归属并清理状态")

        try begin([paths[0], paths[1]])
        _ = surface.updateDestination(CGPoint(x: 100, y: 80))
        configure()
        surface.finishPointer(at: CGPoint(x: 100, y: 80), modifiers: [])
        try check(store.layout == original.applyingDrop([paths[0], paths[1]], intent: .after(folder.id, nil)), "收起完成后在空白释放，多选按原顺序移出")

        try begin([paths[0]])
        _ = surface.updateDestination(CGPoint(x: 100, y: 80))
        configure()
        surface.finishPointer(at: CGPoint(x: 155, y: 180), modifiers: [])
        try check(store.layout == original.applyingDrop([paths[0]], intent: .before(paths[10], nil)), "收起后可继续拖到主页面指定插入位置")

        try begin([paths[0]])
        surface.finishPointer(at: CGPoint(x: 155, y: 180), modifiers: [])
        try check(store.openFolder == folder.id && store.layout == original.applyingDrop([paths[0]], intent: .before(paths[1], folder.id)), "文件夹内排序保持有效")
        print("PASS: folder extraction, quick release, root blank/cell drops, multi-selection, folder dots and Escape cancellation")
    }}
