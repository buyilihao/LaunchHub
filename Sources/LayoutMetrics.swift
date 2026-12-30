// 启动台网格与外围控件度量：按图标尺寸限制单元格宽度并居中分配左右留白，同时统一上下控件间距。
import CoreGraphics

/// 单页/滚动网格的水平布局度量：大屏时以图标尺寸约束单元宽度并扩大两侧留白，小屏时收缩单元与图标以完整容纳所有列。
struct GridColumnMetrics: Equatable {
    let columns: Int
    let sideInset: CGFloat
    let cellWidth: CGFloat
    let spacing: CGFloat
    let tileSize: CGFloat

    var gridWidth: CGFloat { CGFloat(columns) * cellWidth + CGFloat(max(0, columns - 1)) * spacing }

    static let fixedSpacing: CGFloat = 12
    static let maxCellWidthRatio: CGFloat = 2.0
    static let minimumTileSize: CGFloat = 36
    static let labelReserve: CGFloat = 44

    static func resolve(viewportWidth: CGFloat, minimumInset: CGFloat, columns: Int,
                        preferredIconSize: Double, rowHeight: Double) -> GridColumnMetrics {
        let safeColumns = max(1, columns)
        let width = max(0, viewportWidth)
        let inset = min(max(0, minimumInset), width / 2)
        let available = max(0, width - inset * 2)
        let heightFitted = min(CGFloat(max(0, preferredIconSize)),
                               max(minimumTileSize, CGFloat(rowHeight) - labelReserve))
        let gaps = CGFloat(safeColumns - 1) * fixedSpacing
        let fitCell = max(0, (available - gaps) / CGFloat(safeColumns))
        let cellWidth = min(heightFitted * maxCellWidthRatio, fitCell)
        let tileSize = max(0, min(heightFitted, cellWidth))
        let gridWidth = CGFloat(safeColumns) * cellWidth + gaps
        let sideInset = max(0, (width - gridWidth) / 2)
        return GridColumnMetrics(columns: safeColumns, sideInset: sideInset, cellWidth: cellWidth,
                                 spacing: fixedSpacing, tileSize: tileSize)
    }
}

/// 启动台顶部搜索栏与底部控制栏的垂直度量，隐藏程序坞时回收底部为程序坞预留的空间。
enum LauncherChromeMetrics {
    static let searchHeight: CGFloat = 42
    static let searchBottom: CGFloat = 20
    static let controlsTop: CGFloat = 12
    static let controlsHeight: CGFloat = 36
    static let controlsBottomWindow: CGFloat = 20
    static let controlsBottomFullscreenDockVisible: CGFloat = 100
    static let controlsBottomFullscreenDockHidden: CGFloat = 42

    static func searchTop(fullscreen: Bool) -> CGFloat { fullscreen ? 42 : 24 }

    static func controlsBottom(fullscreen: Bool, hideDock: Bool) -> CGFloat {
        guard fullscreen else { return controlsBottomWindow }
        return hideDock ? controlsBottomFullscreenDockHidden : controlsBottomFullscreenDockVisible
    }

    static func contentHeight(viewport: CGFloat, fullscreen: Bool, hideDock: Bool) -> CGFloat {
        let header = searchTop(fullscreen: fullscreen) + searchHeight + searchBottom
        let footer = controlsTop + controlsHeight + controlsBottom(fullscreen: fullscreen, hideDock: hideDock)
        return max(0, viewport - header - footer)
    }
}
