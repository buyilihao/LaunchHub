// 拖拽投放目标解析：结合指针坐标、边缘/页码点翻页、文件夹拖出与重排预览偏移实时更新 Store.dropIntent。

import AppKit

extension InteractionSurface.Surface {
    /// 根据当前指针位置更新投放意图；返回 true 表示已确定有效投放目标。
    @discardableResult func updateDestination(_ point: CGPoint, releasing: Bool = false) -> Bool {
        guard let config, config.store.canDrop else { return false }
        let store = config.store
        let dotPage = config.pageFrames.first(where: { $0.value.insetBy(dx: -5, dy: -8).contains(point) })?.key

        // 拖出文件夹属于容器切换而非网格投放失败；
        // 保持同一指针会话，直到抬起鼠标才真正变更成员归属。
        if let folder = store.openFolder, sourceIdentity?.folder == folder,
           config.permitsGridInteraction, let panel = config.folderBounds,
           !panel.insetBy(dx: -12, dy: -12).contains(point), dotPage == nil {
            exitedFolder = folder
            edgeTarget = nil
            store.cancelPageTurn()
            store.closeFolder()
            setIntent(.after(folder, nil))
            return true
        }

        // 文件夹收起动画期间快速松手必须落到显式的根层级目标，
        // 绝不复用旧文件夹单元格或仍在动画中的根单元格。
        if let folder = exitedFolder, !config.permitsGridInteraction {
            setIntent(.after(folder, nil))
            return true
        }

        // 左右 32 pt 边缘热区与页码圆点均触发跨页拖拽；边缘翻页每次进入仅锁定一次目标页。
        let edgePage = point.x < 32 ? store.page - 1 : point.x > bounds.width - 32 ? store.page + 1 : nil
        if edgePage == nil { edgeTarget = nil } else if edgeTarget == nil { edgeTarget = edgePage }
        let targetPage = dotPage ?? edgeTarget
        if !store.layout.scrolling, let targetPage, targetPage >= 0, targetPage < config.pageCount {
            store.schedulePage(targetPage)
            setIntent(store.layout.pageDrop(targetPage, visible: store.visible, moving: store.dragging, folder: store.openFolder))
            if releasing { store.page = targetPage }
            return true
        }
        store.cancelPageTurn()

        // 文件夹悬停放大后需沿其可见外轮廓保持可接收区域，
        // 否则指针跨过原始图标边界时放大动画会反复闪烁。
        if config.permitsGridInteraction, let intent = store.dropIntent {
            switch intent {
            case .folder(let id), .group(let id):
                if let icon = displayedTile(id)?.regions.first,
                   FolderDropAppearance.expanded(icon).contains(point) { return true }
            default: break
            }
        }

        let onlyApps = store.dragging.allSatisfy { store.apps[$0] != nil }
        if config.permitsGridInteraction, onlyApps,
           let id = config.tiles.keys.first(where: { !store.dragging.contains($0) && displayedTile($0)?.contains(point) == true }) {
            if store.layout.folders.contains(where: { $0.id == id }) { setIntent(.folder(id)); return true }
            if store.openFolder == nil { setIntent(.group(id)); return true }
        }

        // 未填满的页面末尾没有单元格视图可供命中；
        // 落在尾部空白区时插入到本页最后一个保留项之后，而非整个容器末尾。
        if config.permitsGridInteraction, !store.layout.scrolling,
           config.gridBounds?.contains(point) == true,
           let last = store.currentItems.last, let lastCell = config.cells[last],
           point.y >= lastCell.maxY || (point.y >= lastCell.minY && point.x >= lastCell.maxX),
           let target = store.currentItems.last(where: { !store.dragging.contains($0) }) {
            setIntent(.after(target, store.openFolder)); return true
        }

        // 翻页滑动期间仅显式页面目标具备有效几何；
        // 保持拖拽活跃，但不依据目标页尚未落定的单元格触发建夹。
        guard config.permitsGridInteraction,
              let (id, cell) = config.cells.first(where: { $0.value.contains(point) }), !store.dragging.contains(id) else {
            if let folder = exitedFolder, store.openFolder == nil {
                // 从文件夹拖出后松手在根背景上时，放在原文件夹之后；若下方命中可见根单元格则由单元格优先接管。
                setIntent(.after(folder, nil)); return true
            }
            setIntent(nil); return false
        }
        setIntent(point.x < cell.midX ? .before(id, store.openFolder) : .after(id, store.openFolder))
        return true
    }

    /// 叠加实时重排预览位移，返回目标图标当前视觉上的命中区域。
    func displayedTile(_ id: String) -> TileHitArea? {
        guard let config, let tile = config.tiles[id] else { return nil }
        guard !config.reorderOffsets.isEmpty, let offset = config.reorderOffsets[id], offset != .zero else { return tile }
        return tile.offsetBy(dx: offset.width, dy: offset.height)
    }

    func setIntent(_ intent: DropIntent?) {
        guard let store = config?.store, store.dropIntent != intent else { return }
        store.dropIntent = intent
    }

    /// 根据按下起点与当前指针位移计算被拖图标的实时中心点，保持抓取点相对图标不变。
    static func dragCenter(icon: CGRect, origin: CGPoint, pointer: CGPoint) -> CGPoint {
        CGPoint(x: icon.midX + pointer.x - origin.x, y: icon.midY + pointer.y - origin.y)
    }
}
