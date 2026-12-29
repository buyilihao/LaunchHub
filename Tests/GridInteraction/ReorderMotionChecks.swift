import AppKit
import Combine
import SwiftUI

extension GridInteractionChecks {
    @MainActor static func reorderMotion(paths: [String], apps: [String: Application]) throws {
        let ids = Array(paths.prefix(6))
        let cells = Dictionary(uniqueKeysWithValues: ids.enumerated().map { index, id in
            (id, CGRect(x: 10 + (index % 3) * 112, y: 20 + (index / 3) * 140, width: 100, height: 140))
        })
        let tiles = cells.mapValues { TileHitArea(bounds: CGRect(x: $0.minX + 15, y: $0.minY + 10, width: 70, height: 100), iconSize: 70) }
        let order = [ids[1], ids[2], ids[3], ids[0], ids[4], ids[5]]
        let projection = ReorderProjection(before: [ids], after: [order], page: 0, columns: 3, cells: cells, tiles: tiles, pageWidth: 600)!
        try check(projection.offsets[ids[1]] == CGSize(width: -112, height: 0), "相邻图标让出一格")
        try check(projection.offsets[ids[3]] == CGSize(width: 224, height: -140), "跨行补位连续移动至真实槽位")
        try check(projection.destinations[ids[0]] == tiles[ids[3]]?.regions.first, "拖动图标落到候选顺序的槽位")
        try check(projection.offsets[ids[4]] == .zero, "不受影响的图标不能移动")
        let across = ReorderProjection(before: [Array(ids.prefix(3)), Array(ids.suffix(3))],
            after: [[ids[1], ids[2]], [ids[0], ids[3], ids[4], ids[5]]], page: 0, columns: 3, cells: cells, tiles: tiles, pageWidth: 600)!
        try check(across.offsets[ids[0]] == CGSize(width: 600, height: 0), "跨页落点包含页面位移，不能飞向错误页面")
        try check(ReorderProjection(before: [ids], after: [order], page: 0, columns: 3, cells: [:], tiles: [:], pageWidth: 600) == nil, "未布局的离屏页面不能伪造落点")

        let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("reorder-layout.json")
        let store = Store(stateURL: url); store.apps = apps; store.layout.order = ids
        store.layout.columns = 3; store.layout.rows = 2; store.layout.sort = "custom"
        let original = store.layout
        store.dragging = [ids[0]]; store.dropIntent = .after(ids[3], nil)
        let candidate = try original.applyingDrop(store.dragging, intent: store.dropIntent!)
        try check(store.reorderPages(in: candidate) == [order] && store.layout == original && !FileManager.default.fileExists(atPath: url.path), "悬停预览不发布或保存布局")
        store.cancelDrag()
        try check(store.layout == original, "取消预览保持原始布局")
        store.dragging = [ids[0]]; store.dropIntent = .after(ids[3], nil)
        var captured = false
        store.finishDrop(beforeReordering: { moving, saved in
            captured = moving == [ids[0]] && saved == candidate && store.layout == original && !store.dragging.isEmpty
        })
        try check(captured && store.layout == candidate && store.dragging.isEmpty, "保存成功后发布前开始普通换位落点动画")
        try check(try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url)) == candidate, "动画不延迟真实布局持久化")
        let invalid = Store(stateURL: URL(fileURLWithPath: CommandLine.arguments[1])); invalid.apps = apps; invalid.layout = original
        invalid.dragging = [ids[0]]; invalid.dropIntent = .after(ids[3], nil)
        var falseSuccess = false
        invalid.finishDrop(beforeReordering: { _, _ in falseSuccess = true })
        try check(!falseSuccess && invalid.layout == original && invalid.error != nil, "失败不得播放成功换位动画")
        print("PASS: reorder preview, row/page destinations, cancellation, save-before-animation and failure isolation")
    }
}
