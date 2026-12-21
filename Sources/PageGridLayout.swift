// 单页固定网格布局（SwiftUI.Layout）：按确定列数、行高与间距定位已分页图块，不依赖懒加载可视区。

import SwiftUI

/// 单页包含有限且已分页的图块集合；其摆放完全确定，不随动画中的可见区域变化，区别于滚动 LazyVGrid。
struct PageGridLayout: SwiftUI.Layout {
    let columns: Int
    let width: CGFloat
    let rowHeight: CGFloat
    let spacing: CGFloat = 12

    /// 计算第 index 个图块在页内的确定性矩形；同时供外部预计算 computedCells 命中框。
    func frame(at index: Int) -> CGRect {
        let cellWidth = max(0, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        return CGRect(x: CGFloat(index % columns) * (cellWidth + spacing),
                      y: CGFloat(index / columns) * rowHeight, width: cellWidth, height: rowHeight)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: width, height: CGFloat((subviews.count + columns - 1) / columns) * rowHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for index in subviews.indices {
            let rect = frame(at: index).offsetBy(dx: bounds.minX, dy: bounds.minY)
            subviews[index].place(at: rect.origin, anchor: .topLeading,
                                 proposal: ProposedViewSize(width: rect.width, height: rect.height))
        }
    }
}
