// 分页挂载范围状态机：控制滑动过程中需保持存活的页面区间以及落定后的邻页预热回收。

import Foundation

/// 滑动未结束前保持沿途跨越的所有页面存活；反向翻页可能在旧动画完成前触发，因此仅最新 revision 的完成回调允许回收旧页。
struct PageMountState: Equatable {
    private(set) var pages: ClosedRange<Int>
    private(set) var revision: UInt64 = 0

    init(index: Int) { pages = index...index }

    /// 开始一次翻页：动画切换时并集扩展区间覆盖途经页，非动画跳转直接收敛到目标页。
    mutating func begin(index: Int, animated: Bool) -> UInt64 {
        revision &+= 1
        pages = animated ? min(pages.lowerBound, index)...max(pages.upperBound, index) : index...index
        return revision
    }

    mutating func complete(_ revision: UInt64, index: Int) {
        guard revision == self.revision else { return }
        pages = index...index
    }

    mutating func complete(_ revision: UInt64, index: Int, pageCount: Int, warmNeighbors: Bool) {
        guard revision == self.revision else { return }
        pages = Self.settledRange(around: index, pageCount: pageCount, warmNeighbors: warmNeighbors)
    }

    mutating func warm(around index: Int, pageCount: Int, enabled: Bool) {
        pages = Self.settledRange(around: index, pageCount: pageCount, warmNeighbors: enabled)
    }

    /// 计算稳定态挂载范围；开启 warmNeighbors 时预挂载当前页左右各一页以减少首帧抖动。
    static func settledRange(around index: Int, pageCount: Int, warmNeighbors: Bool) -> ClosedRange<Int> {
        guard pageCount > 0 else { return index...index }
        let clamped = max(0, min(index, pageCount - 1))
        guard warmNeighbors else { return clamped...clamped }
        return max(0, clamped - 1)...min(pageCount - 1, clamped + 1)
    }
}
