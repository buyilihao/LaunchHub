// 拖拽预览与落位飞行动画扩展：为 LauncherView 提供文件夹吸收与重排移位的过渡呈现。
// 飞行期间通过 GridInteractionGate 锁定容器交互，结束后无动画复位临时偏移。

import SwiftUI
import AppKit

/// 跟随指针移动的拖拽图标浮层，仅观察 DragVisualState 以避免触发主视图重建。
struct DragPreview: View {
    @ObservedObject var visual: DragVisualState
    let image: NSImage
    let size: CGFloat

    var body: some View {
        if let point = visual.point {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .position(point)
                .allowsHitTesting(false)
        }
    }
}

extension LauncherView {
    /// 构造入组或合入文件夹时的图标飞行快照，并在飞行期间维持原页面槽位不变。
    func animateFolderDrop(_ receipt: FolderDropReceipt, candidate: Layout, start: CGRect, destination: CGRect) {
        guard !reduceMotion,
              let folder = candidate.folders.first(where: { $0.id == receipt.folder }) else { return }
        let members = folder.apps.filter { !candidate.hidden.contains($0) && store.apps[$0] != nil }
        let flyingIDs = Set(receipt.moving + (receipt.replacedApp.map { [$0] } ?? []))
        let sprites = members.enumerated().compactMap { index, id -> FolderDropFlight.Sprite? in
            guard flyingIDs.contains(id), let app = store.apps[id] else { return nil }
            return .init(id: id, image: app.icon, start: id == receipt.replacedApp ? FolderDropAppearance.expanded(destination) : start, memberIndex: index)
        }
        let preview = AppArtwork.folder(icons: members.map { flyingIDs.contains($0) ? nil : store.apps[$0]?.icon })
        // 吸收图标期间保留原有槽位，避免位于目标之前的来源项在飞行中途导致文件夹移位。
        let pages = store.displayedPages.map { page in page.map { $0 == receipt.replacedApp ? receipt.folder : $0 } }
        dropFlight = FolderDropFlight(sprites: sprites, folder: receipt.folder, moving: Set(receipt.moving),
            destination: FolderDropAppearance.expanded(destination), preview: preview,
            pages: pages, page: store.page, revision: interactionGate.beginContainer())
    }

    /// 立即中止所有进行中的落位飞行呈现，并释放对应的交互门控修订号。
    func finishDropPresentation() {
        finishReorderPresentation()
        guard let flight = dropFlight else { return }
        dropFlight = nil
        interactionGate.completeContainer(flight.revision)
    }

    /// 无动画重置重排临时偏移，避免切页或取消拖拽时产生回弹。
    func resetReorderOffsets() {
        var transaction = Transaction(); transaction.disablesAnimations = true
        withTransaction(transaction) { reorderOffsets = [:] }
    }

    /// 结束重排落位飞行并无动画清除临时位移，同时解除容器交互锁定。
    func finishReorderPresentation() {
        let revision = reorderFlight?.revision
        var transaction = Transaction(); transaction.disablesAnimations = true
        withTransaction(transaction) { reorderFlight = nil; reorderOffsets = [:] }
        if let revision { interactionGate.completeContainer(revision) }
    }

    /// 基于当前命中几何与候选布局，投影重排后的目标位置及相邻图块的让位偏移。
    func reorderProjection(_ candidate: Layout) -> ReorderProjection? {
        guard store.layout.scrolling || hitGeometry.gridBounds != nil else { return nil }
        let before = store.layout.scrolling ? [store.visible] : store.displayedPages
        return ReorderProjection(before: before, after: store.reorderPages(in: candidate),
            page: store.layout.scrolling ? 0 : store.page, columns: store.layout.columns,
            cells: hitGeometry.cells, tiles: hitGeometry.tiles, pageWidth: hitGeometry.gridBounds?.width ?? 0)
    }

    /// 启动重排落位飞行动画，并同步设置其余图块的让位偏移。
    func animateReorderDrop(_ moving: [String], candidate: Layout, start: CGRect) {
        guard !reduceMotion, let projection = reorderProjection(candidate) else { return }
        let sprites = moving.compactMap { id -> ReorderDropFlight.Sprite? in
            guard let end = projection.destinations[id] else { return nil }
            return .init(id: id, image: store.apps[id]?.icon ?? store.folderIcon(id), start: start, end: end)
        }
        guard !sprites.isEmpty else { return }
        reorderOffsets = projection.offsets
        reorderFlight = ReorderDropFlight(sprites: sprites, moving: Set(moving),
            pages: store.layout.scrolling ? [store.visible] : store.displayedPages, page: store.page,
            revision: interactionGate.beginContainer())
    }

    /// 判断指定项当前是否作为文件夹落位或建组高亮目标。
    func isFolderDropTarget(_ id: String) -> Bool {
        if dropFlight?.folder == id { return true }
        switch store.dropIntent {
        case .folder(let target), .group(let target): return target == id
        default: return false
        }
    }

    /// 返回指定图块当前应显示的插入边指示（前/后/无）。
    func dropEdge(for id: String) -> TileDropEdge {
        guard let intent = store.dropIntent, intent.target == id else { return .none }
        switch intent {
        case .before: return .before
        case .after: return .after
        case .group, .folder, .append: return .none
        }
    }
}
