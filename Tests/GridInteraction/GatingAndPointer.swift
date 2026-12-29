import AppKit
import Combine
import SwiftUI

extension GridInteractionChecks {
    @MainActor static func gatingAndPointer(paths: [String], apps: [String: Application]) throws {
        let store = Store(stateURL: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("layout.json"))
        store.layout.columns = 3; store.layout.rows = 2; store.layout.order = paths; store.layout.sort = "custom"
        store.apps = apps
        store.presented = true
        let gate = GridInteractionGate()
        let first = GridInteractionIdentity(store: store)
        try check(!gate.permits(first, presented: true), "未完成开场和布局时不能命中网格")
        let pageRevision = gate.beginPage(first)
        try check(gate.completePage(pageRevision, identity: first), "初始页完成")
        try check(!gate.permits(first, presented: true), "页就绪不能越过开场门控")
        let showRevision = gate.beginPresentation(true)
        try check(gate.completePresentation(showRevision, visible: true) && gate.permits(first, presented: true), "开场完成后才允许命中")

        let surface = InteractionSurface.Surface(frame: NSRect(x: 0, y: 0, width: 500, height: 500))
        func configuration(_ identity: GridInteractionIdentity) -> InteractionSurface {
            InteractionSurface(store: store,
                tiles: [paths[7]: TileHitArea(bounds: CGRect(x: 160, y: 160, width: 80, height: 80), iconSize: 80)],
                cells: [paths[7]: CGRect(x: 150, y: 150, width: 100, height: 100)],
                pageFrames: [1: CGRect(x: 300, y: 440, width: 20, height: 32)], uninstallFrames: [:], pageCount: 2,
                identity: identity, gate: gate, gridBounds: CGRect(x: 20, y: 100, width: 460, height: 300), onMarquee: { _ in })
        }
        surface.config = configuration(first)
        try check(surface.config!.permitsGridInteraction, "静止页的交互仍然有效")
        store.page = 1
        try check(!surface.config!.permitsGridInteraction && surface.config!.blocksGridPointer(at: CGPoint(x: 200, y: 200)), "模型先翻页、旧配置尚未更新的窗口也必须阻止误点")
        try check(!surface.config!.blocksGridPointer(at: CGPoint(x: 310, y: 450)), "门控不能阻止网格以外的页码圆点")

        let second = GridInteractionIdentity(store: store)
        let pendingSecond = gate.beginPage(second)
        surface.config = configuration(second)
        store.dragging = [paths[0]]; store.dropIntent = .group(paths[7])
        surface.origin = CGPoint(x: 70, y: 150); surface.source = paths[0]; surface.sourceIdentity = first; surface.moved = true
        let beforeDrop = store.layout
        try check(!surface.updateDestination(CGPoint(x: 200, y: 200)) && store.dropIntent == nil, "过渡中不能按新页最终坐标合组")
        try check(store.dragging == [paths[0]] && surface.moved, "过渡中继续移动不能结束跨页拖动")
        surface.finishPointer(at: CGPoint(x: 200, y: 200), modifiers: [])
        try check(store.layout == beforeDrop && store.dragging.isEmpty && surface.origin == nil, "过渡中释放在普通单元格应取消这次放置")

        store.page = 0; surface.config = configuration(first)
        _ = gate.beginPage(first)
        store.dragging = [paths[0]]
        surface.origin = CGPoint(x: 70, y: 150); surface.source = paths[0]; surface.sourceIdentity = first; surface.moved = true
        let explicitIntent = store.layout.pageDrop(1, visible: store.visible, moving: store.dragging, folder: nil)
        let expected = try store.layout.applyingDrop(store.dragging, intent: explicitIntent)
        surface.finishPointer(at: CGPoint(x: 310, y: 450), modifiers: [])
        try check(store.layout == expected && store.layout.folders.isEmpty && store.page == 1, "过渡中明确释放到页码仍按 pageDrop 移动且不会误合组")
        store.cancelPageTurn()

        let currentSecond = GridInteractionIdentity(store: store)
        let latestSecond = gate.beginPage(currentSecond)
        try check(!gate.completePage(pendingSecond, identity: second), "旧翻页动画完成不能解除新一轮门控")
        try check(gate.completePage(latestSecond, identity: currentSecond), "最新翻页完成才能解除门控")
        surface.config = configuration(currentSecond)
        store.dragging = [paths[0]]
        try check(surface.updateDestination(CGPoint(x: 200, y: 200)) && store.dropIntent == .group(paths[7]), "动画完成后恢复普通合组目标")
        var hoverChanges = 0
        let observation = store.$dropIntent.dropFirst().sink { _ in hoverChanges += 1 }
        _ = surface.updateDestination(CGPoint(x: 202, y: 202))
        _ = surface.updateDestination(CGPoint(x: 155, y: 200))
        try check(hoverChanges == 0 && store.dropIntent == .group(paths[7]), "目标内连续移动及放大边缘不能清空再重设悬停状态")
        _ = surface.updateDestination(CGPoint(x: 140, y: 140))
        try check(hoverChanges == 1 && store.dropIntent == nil, "移出放大目标后清除悬停状态")
        observation.cancel()
        let grabbed = CGRect(x: 80, y: 100, width: 80, height: 80)
        try check(InteractionSurface.Surface.dragCenter(icon: grabbed, origin: CGPoint(x: 90, y: 110), pointer: CGPoint(x: 100, y: 130)) == CGPoint(x: 130, y: 160), "拖动保持按下点偏移，不能跳到鼠标中心")
        // A wider label must not turn the empty space alongside the icon into
        // an app target, while the full cell remains useful for insertion drops.
        let hit = TileHitArea(bounds: CGRect(x: 150, y: 150, width: 100, height: 100), iconSize: 70)
        surface.config?.tiles[paths[7]] = hit
        try check(hit.contains(CGPoint(x: 200, y: 180)) && hit.contains(CGPoint(x: 155, y: 240)), "图标和名称均可点击")
        for point in [CGPoint(x: 155, y: 180), CGPoint(x: 200, y: 225)] {
            try check(!hit.contains(point), "图标侧边及名称上方空白不能命中应用")
            try check(surface.updateDestination(point) && (store.dropIntent == .before(paths[7], nil) || store.dropIntent == .after(paths[7], nil)), "空白仍可作为排序插入位置，不能合组")
        }
        try check(!hit.intersects(CGRect(x: 150, y: 175, width: 8, height: 8)), "框选单元空白不能选中应用")
        store.cancelDrag()
        surface.source = paths[7]; surface.sourceIdentity = currentSecond
        surface.finishPointer(at: CGPoint(x: 155, y: 180), modifiers: [.command])
        try check(store.selection.isEmpty, "按下图标后移至空白释放不能选中应用")
        surface.source = paths[7]; surface.sourceIdentity = currentSecond
        surface.finishPointer(at: CGPoint(x: 200, y: 180), modifiers: [.command])
        try check(store.selection == [paths[7]], "图标内释放仍能选中应用")
        store.selection = []
        store.query = "GridFixture"
        try check(!surface.config!.permitsGridInteraction, "搜索改变后不能沿用上一组图标坐标")
        store.query = ""; store.openFolder = "another-folder"
        try check(!surface.config!.permitsGridInteraction, "文件夹改变后不能沿用上一组图标坐标")
        store.openFolder = nil

        let openingFolder = gate.beginContainer()
        try check(!gate.permits(currentSecond, presented: true), "文件夹展开未完成时不能用最终坐标命中")
        let closingFolder = gate.beginContainer()
        try check(!gate.completeContainer(openingFolder), "旧展开回调不能解锁正在收起的文件夹")
        try check(gate.completeContainer(closingFolder) && gate.permits(currentSecond, presented: true), "最新容器动画完成后恢复命中")
        store.dragging = [paths[0]]; store.dropIntent = .group(paths[7])
        let beforeLanding = store.layout
        var capturedPresentation = false
        let receipt = store.finishDrop(beforePublishing: { receipt, candidate in
            capturedPresentation = store.layout == beforeLanding && !store.dragging.isEmpty && candidate != beforeLanding && receipt.replacedApp == paths[7]
        })
        try check(capturedPresentation, "保存成功后、发布新布局前捕获旧位置，飞行时不能提前补位")
        try check(receipt?.moving == [paths[0]] && store.layout.folders.contains(where: { $0.id == receipt?.folder && $0.apps.contains(paths[7]) }), "成功保存后返回实际新建文件夹供动画定位")
        try check(store.dragging.isEmpty && store.dropIntent == nil, "动画与拖动状态分离，释放后清理拖动")
        let invalidStore = Store(stateURL: URL(fileURLWithPath: CommandLine.arguments[1]))
        invalidStore.layout = beforeLanding; invalidStore.apps = store.apps
        invalidStore.dragging = [paths[0]]; invalidStore.dropIntent = .group(paths[7])
        var animatedFailure = false
        _ = invalidStore.finishDrop(beforePublishing: { _, _ in animatedFailure = true })
        try check(!animatedFailure && invalidStore.layout == beforeLanding && invalidStore.error != nil, "保存失败不能开始收纳动画或改变布局")
        let hiding = gate.beginPresentation(false)
        let reopening = gate.beginPresentation(true)
        try check(!gate.completePresentation(hiding, visible: false), "重开不能被旧隐藏动画完成回调覆盖")
        try check(!gate.permits(currentSecond, presented: true), "重开过程中继续阻止网格命中")
        try check(gate.completePresentation(reopening, visible: true) && gate.permits(currentSecond, presented: true), "最新开场完成恢复网格")
        try check(!gate.permits(currentSecond, presented: false), "隐藏的窗口不能接收网格操作")
        print("PASS: animation revisions, presentation/page/context gates, stale native configurations, dot pointer forwarding, continuing cross-page drags, cancelled transitional cell drops and explicit page drops")
    }
}
