// Store 拖拽与放置扩展：管理拖拽集合、边缘延迟翻页以及放置结果的持久化提交。
// 依赖 Layout.applyingDrop 生成候选布局，并在发布前通知 UI 采集过渡动画几何信息。

import SwiftUI

/// 拖入文件夹或合组完成后的回执，用于驱动 UI 入组动画。
struct FolderDropReceipt {
    let folder: String
    let moving: [String]
    let replacedApp: String?
}
/// 独立托管高频更新的拖拽指针位置，避免拖移过程中触发整个 Store 重绘。
@MainActor final class DragVisualState: ObservableObject {
    @Published var point: CGPoint?
}

extension Store {
    var canDrop: Bool { !dragging.isEmpty && layout.sort == "custom" && query.isEmpty && !settings && !reorganizing }
    /// 开始拖拽：命中已选项目时按当前可见顺序整体拖动，否则仅拖动单项。
    func beginDrag(_ id: String) -> Bool {
        guard query.isEmpty, !settings, !reorganizing else {
            error = "请先清空搜索后拖拽。"; return false
        }
        guard materializeCustomOrderIfNeeded() else { return false }
        cancelPageTurn()
        dragging = selection.contains(id) ? visible.filter { selection.contains($0) } : [id]
        return true
    }
    /// 动态排序视图首次拖拽时将当前显示顺序固化为自定义顺序，使用户仍可拖拽调整位置。
    private func materializeCustomOrderIfNeeded() -> Bool {
        guard layout.sort != "custom" else { return true }
        var candidate = layout
        let base = layout
        func reorder(_ members: [String], visible: Set<String>) -> [String] {
            var sorted = projection.sorted(Array(visible), layout: base, apps: apps).makeIterator()
            return members.map { visible.contains($0) ? sorted.next()! : $0 }
        }
        let folderIDs = Set(candidate.folders.map(\.id))
        let rootVisible = Set(candidate.order.filter { folderIDs.contains($0) || (apps[$0] != nil && !candidate.hidden.contains($0)) })
        candidate.order = reorder(candidate.order, visible: rootVisible)
        candidate.pageStarts = nil
        for index in candidate.folders.indices {
            let folder = candidate.folders[index]
            let visible = Set(folder.apps.filter { apps[$0] != nil && !candidate.hidden.contains($0) })
            candidate.folders[index].apps = reorder(folder.apps, visible: visible)
            candidate.folders[index].pageStarts = nil
        }
        candidate.sort = "custom"
        candidate.descending = false
        do {
            if candidate != layout { try persist(candidate); layout = candidate; clampPage() }
            return true
        } catch {
            self.error = "保存布局失败：\(error.localizedDescription)"
            return false
        }
    }
    func cancelDrag() {
        if !dragging.isEmpty { dragging = [] }
        if dropIntent != nil { dropIntent = nil }
        dragPoint = nil
        cancelPageTurn()
    }
    func cancelPageTurn() { pageTurnTask?.cancel(); pageTurnTask = nil; pendingPage = nil }
    /// 拖拽悬停页面边缘 500ms 后自动翻页，同一目标页去重调度。
    func schedulePage(_ next: Int) {
        guard next != page, pendingPage != next else { return }
        cancelPageTurn(); pendingPage = next
        pageTurnTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, self.canDrop else { return }
            self.page = next; self.dropIntent = nil; self.pendingPage = nil
        }
    }
    /// 提交当前放置意图：先校验并落盘候选布局，再触发动画前回调并发布新布局。
    @discardableResult func finishDrop(beforeReordering: (([String], Layout) -> Void)? = nil, beforePublishing: ((FolderDropReceipt, Layout) -> Void)? = nil) -> FolderDropReceipt? {
        defer { cancelDrag() }
        guard canDrop, let intent = dropIntent else { return nil }
        do {
            let candidate = try layout.applyingDrop(dragging, intent: intent)
            let receipt: FolderDropReceipt?
            switch intent {
            case .folder(let id): receipt = FolderDropReceipt(folder: id, moving: dragging, replacedApp: nil)
            case .group(let target):
                let existing = Set(layout.folders.map(\.id))
                guard let created = candidate.folders.first(where: { !existing.contains($0.id) }) else {
                    throw LayoutError.invalid("合组完成后未找到新文件夹")
                }
                receipt = FolderDropReceipt(folder: created.id, moving: dragging, replacedApp: target)
            default: receipt = nil
            }
            try persist(candidate)
            // 在发布新顺序前捕获呈现几何信息；若持久化失败则不会启动成功动画。
            if let receipt { beforePublishing?(receipt, candidate) }
            else if candidate != layout { beforeReordering?(dragging, candidate) }
            layout = candidate; selection = []
            clampPage()
            return receipt
        } catch { self.error = "移动失败：\(error.localizedDescription)"; return nil }
    }
}
