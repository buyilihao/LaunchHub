import AppKit
import Combine
import SwiftUI

extension PagedInteractionChecks {
    @MainActor static func folderDrops(_ fixture: PagedInteractionFixture) throws {
        let store = fixture.store, paths = fixture.paths, window = fixture.window
        let beforeTailDrop = store.layout
        let targetFolder = Folder(name: "稳定收纳目标", apps: Array(paths[12..<18]))
        var folderDropLayout = beforeTailDrop
        folderDropLayout.folders = [targetFolder]
        folderDropLayout.order = [paths[0], targetFolder.id, paths[1], paths[2]]
        for moving in [[paths[0]], [paths[2]], [paths[0], paths[2]]] {
            for side in 0..<4 {
                store.layout = folderDropLayout; store.page = 0; fixture.settle()
                guard let active = fixture.surface(window.contentView!), let config = active.config,
                      let target = config.tiles[targetFolder.id]?.regions.first, let cell = config.cells[targetFolder.id],
                      let source = config.tiles[moving[0]]?.regions.first else { throw LayoutError.invalid("缺少文件夹拖入测试布局") }
                store.selection = Set(moving)
                try check(store.beginDrag(moving[0]), "开始应用拖入文件夹")
                active.source = moving[0]; active.sourceIdentity = config.identity; active.origin = CGPoint(x: source.midX, y: source.midY); active.moved = true
                store.dragIconSize = source.width
                let approaches = [CGPoint(x: cell.minX + 2, y: target.midY), CGPoint(x: cell.maxX - 2, y: target.midY),
                                  CGPoint(x: target.midX, y: cell.minY + 2), CGPoint(x: target.midX, y: cell.maxY - 2)]
                try check(active.updateDestination(approaches[side]), "靠近文件夹边缘仍显示排序落点")
                fixture.settle()
                try check(active.displayedTile(targetFolder.id)?.regions.first == target && store.layout == folderDropLayout,
                          "靠近文件夹边缘时，预排序不能把收纳目标移走")
                let center = CGPoint(x: target.midX, y: target.midY)
                try check(active.updateDestination(center) && store.dropIntent == .folder(targetFolder.id), "移到原位置中心应进入文件夹收纳")
                fixture.settle()
                let expandedEdge = CGPoint(x: target.minX - target.width * 0.08, y: target.midY)
                try check(active.updateDestination(expandedEdge) && store.dropIntent == .folder(targetFolder.id), "放大后在边缘移动应保持同一收纳目标")
                store.dragPoint = center
                active.finishPointer(at: center, modifiers: [])
                let landingDeadline = Date().addingTimeInterval(5)
                repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
                while active.config?.permitsGridInteraction != true && Date() < landingDeadline
                try check(store.error == nil && store.layout.folders.first?.apps == targetFolder.apps + moving && store.dragging.isEmpty,
                          "从两侧或上下靠近后松手应成功收纳，支持前后位置和多选")
                try check(active.config?.permitsGridInteraction == true, "收纳动画结束后恢复交互")
                try check(try JSONDecoder().decode(Layout.self, from: Data(contentsOf: store.stateURL)) == store.layout,
                          "文件夹收纳结果持久化")
            }
        }
        // Ordinary sorting still commits and animates after releasing; keeping
        // folder targets stationary must not disable reordering itself.
        store.layout = folderDropLayout; store.page = 0; fixture.settle()
        guard let sorting = fixture.surface(window.contentView!), let sortConfig = sorting.config,
              let sortCell = sortConfig.cells[paths[1]], let sortIcon = sortConfig.tiles[paths[1]]?.regions.first,
              let sortSource = sortConfig.tiles[paths[0]]?.regions.first else { throw LayoutError.invalid("缺少普通排序测试布局") }
        try check(store.beginDrag(paths[0]), "开始普通排序")
        sorting.source = paths[0]; sorting.sourceIdentity = sortConfig.identity
        sorting.origin = CGPoint(x: sortSource.midX, y: sortSource.midY); sorting.moved = true
        let insertion = CGPoint(x: sortCell.maxX - 2, y: sortIcon.midY)
        try check(sorting.updateDestination(insertion) && store.dropIntent == .after(paths[1], nil), "普通排序保持插入标记")
        fixture.settle()
        try check(sorting.config?.reorderOffsets.values.allSatisfy { $0 == .zero } == true, "松手前所有目标保持原位")
        store.dragPoint = insertion; store.dragIconSize = sortSource.width
        sorting.finishPointer(at: insertion, modifiers: [])
        let sortDeadline = Date().addingTimeInterval(5)
        repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        while sorting.config?.permitsGridInteraction != true && Date() < sortDeadline
        try check(store.layout == folderDropLayout.applyingDrop([paths[0]], intent: .after(paths[1], nil)) && sorting.config?.permitsGridInteraction == true,
                  "松手后正常完成排序与落位动画")
        store.layout = beforeTailDrop
    }
}
