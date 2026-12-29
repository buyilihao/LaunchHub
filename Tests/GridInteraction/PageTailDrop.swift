import AppKit
import Combine
import SwiftUI

extension GridInteractionChecks {
    @MainActor static func pageTailDrop(paths: [String], apps: [String: Application]) throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        for inFolder in [false, true] {
            for firstCount in [3, 4, 5] {
                let url = root.appendingPathComponent("tail-\(inFolder)-\(firstCount).json")
                let store = Store(stateURL: url)
                store.apps = apps; store.presented = true
                store.layout.columns = 3; store.layout.rows = 2; store.layout.sort = "custom"
                let members = Array(paths.prefix(8))
                let folder = Folder(name: "末尾拖入", apps: members, pageStarts: [members[firstCount]])
                if inFolder {
                    store.layout.folders = [folder]; store.layout.order = [folder.id]; store.openFolder = folder.id
                } else {
                    store.layout.order = members; store.layout.pageStarts = [members[firstCount]]
                }
                let original = store.layout
                let moving = Array(members[firstCount..<min(firstCount + 2, 6)])
                store.page = 1; store.selection = Set(moving)
                try check(store.beginDrag(moving[0]), "第二页开始跨页拖动")
                let sourceIdentity = GridInteractionIdentity(store: store)
                store.page = 0
                let identity = GridInteractionIdentity(store: store)
                let gate = GridInteractionGate()
                _ = gate.completePresentation(gate.beginPresentation(true), visible: true)
                let revision = gate.beginPage(identity)
                let layout = PageGridLayout(columns: 3, width: 324, rowHeight: 100)
                let cells = Dictionary(uniqueKeysWithValues: store.currentItems.enumerated().map {
                    ($0.element, layout.frame(at: $0.offset).offsetBy(dx: 50, dy: 100))
                })
                let tiles = cells.mapValues { TileHitArea(bounds: CGRect(x: $0.midX - 30, y: $0.minY + 10, width: 60, height: 80), iconSize: 60) }
                let surface = InteractionSurface.Surface(frame: CGRect(x: 0, y: 0, width: 424, height: 400))
                surface.config = InteractionSurface(store: store, tiles: tiles, cells: cells, pageFrames: [:], uninstallFrames: [:], pageCount: 2,
                    identity: identity, gate: gate, gridBounds: CGRect(x: 0, y: 100, width: 424, height: 200), onMarquee: { _ in })
                surface.source = moving[0]; surface.sourceIdentity = sourceIdentity; surface.moved = true
                surface.origin = CGPoint(x: 100, y: 150)
                let empty = layout.frame(at: firstCount).offsetBy(dx: 50, dy: 100)
                let point = CGPoint(x: empty.midX, y: empty.midY)
                try check(!surface.updateDestination(point) && store.dropIntent == nil, "翻页动画中仍拒绝末尾落点")
                _ = gate.completePage(revision, identity: identity)
                for outside in [CGPoint(x: 40, y: 150), CGPoint(x: 200, y: 90), CGPoint(x: 200, y: 310)] {
                    try check(!surface.updateDestination(outside) && store.dropIntent == nil, "页首旁边或网格外空白不能追加应用")
                }
                let target = members[firstCount - 1]
                let container = inFolder ? folder.id : nil
                try check(surface.updateDestination(point) && store.dropIntent == .after(target, container), "跨页拖到末尾空槽应追加到当前页最后一个图标后")
                try check(store.layout == original, "悬停不能提前保存排序")
                surface.finishPointer(at: point, modifiers: [])
                let expected = try original.applyingDrop(moving, intent: .after(target, container))
                try check(store.error == nil && store.layout == expected && store.dragging.isEmpty, "释放后提交末尾落点并结束拖动")
                try check(store.displayedPages[0] == Array(members.prefix(firstCount)) + moving, "移动后图标留在第一页末尾，不追加到整个列表末尾")
                try check(store.displayedPages[1] == Array(members.dropFirst(firstCount + moving.count)), "第二页剩余成员与分页边界保持正确")
                try check(try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url)) == expected, "末尾跨页移动必须持久化")
            }
        }
        print("PASS: cross-page tail drops, empty rows/slots, root/folder containers, multi-selection, transition gating and persistence")
    }
}
