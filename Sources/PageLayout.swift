// 显式分页边界计算与 Layout 分页扩展：维护手动分页段及跨页拖拽定位逻辑。

import Foundation

/// 分页边界为 nil 时按容量自动紧密排页；存在显式边界时保留导入布局中的未满短页。
struct PageLayout {
    /// 按显式页首将完整顺序切分为若干段。
    static func segments(_ order: [String], starts: [String]?) -> [[String]] {
        let boundaries = Set(starts ?? [])
        var result: [[String]] = []
        for id in order {
            if result.isEmpty || boundaries.contains(id) { result.append([]) }
            result[result.count - 1].append(id)
        }
        return result
    }
    static func pages(_ order: [String], starts: [String]?, visible: Set<String>, capacity: Int) -> [[String]] {
        precondition(capacity > 0)
        return segments(order, starts: starts).flatMap { segment in
            let members = segment.filter { visible.contains($0) }
            return stride(from: 0, to: members.count, by: capacity).map { Array(members[$0..<min($0 + capacity, members.count)]) }
        }
    }
    /// 校验所有显式页首均存在于 order、互不重复、不在索引 0 且按顺序严格递增。
    static func validate(_ starts: [String]?, order: [String]) throws {
        guard let starts else { return }
        let indexes = starts.compactMap { order.firstIndex(of: $0) }
        guard indexes.count == starts.count, Set(starts).count == starts.count, indexes.allSatisfy({ $0 > 0 }), indexes == indexes.sorted() else { throw LayoutError.invalid("分页边界无效") }
    }
    /// 移除元素后重新提取各非空段的首项作为新边界，空段自动合并。
    static func removing(_ removed: Set<String>, order: [String], starts: [String]?) -> [String]? {
        guard starts != nil else { return nil }
        return segments(order, starts: starts).map { $0.filter { !removed.contains($0) } }.filter { !$0.isEmpty }.dropFirst().compactMap(\.first)
    }
    static func replacing(_ old: String, with new: String?, starts: inout [String]?) {
        guard let index = starts?.firstIndex(of: old) else { return }
        if let new { starts?[index] = new } else { starts?.remove(at: index) }
    }
}
extension Layout {
    func displayPages(_ visible: [String], folder: String? = nil, preserve: Bool = true) -> [[String]] {
        let container = folder.flatMap { id in folders.first { $0.id == id } }
        return PageLayout.pages(preserve ? (container?.apps ?? order) : visible,
                                starts: preserve ? (folder == nil ? pageStarts : container?.pageStarts) : nil,
                                visible: Set(visible), capacity: columns * rows)
    }
    /// 计算拖拽至目标页空白区域时的放置意图：存在显式边界时优先插入该页首个非移动项之前。
    func pageDrop(_ target: Int, visible: [String], moving: [String], folder: String?) -> DropIntent {
        let boundaries = folder == nil ? pageStarts : folders.first { $0.id == folder }?.pageStarts
        guard boundaries != nil else { return .pageStart(target, size: columns * rows, displayed: visible, moving: moving, folder: folder) }
        let pages = displayPages(visible, folder: folder)
        guard target < pages.count else { return .append(folder) }
        if let first = pages[target].first(where: { !moving.contains($0) }) { return .before(first, folder) }
        if let next = pages.dropFirst(target + 1).flatMap({ $0 }).first(where: { !moving.contains($0) }) { return .before(next, folder) }
        return .append(folder)
    }
}
