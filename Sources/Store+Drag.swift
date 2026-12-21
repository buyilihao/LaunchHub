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
        guard layout.sort == "custom", query.isEmpty, !settings, !reorganizing else {
            error = "请先清空搜索并切换到自定义排序后拖拽。"; return false
        }
        cancelPageTurn()
        dragging = selection.contains(id) ? visible.filter { selection.contains($0) } : [id]
        return true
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
