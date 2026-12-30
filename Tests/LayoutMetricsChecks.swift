import CoreGraphics
import Foundation

@main struct LayoutMetricsChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw NSError(domain: message, code: 1) }
    }
    static func close(_ lhs: CGFloat, _ rhs: CGFloat, _ tolerance: CGFloat = 0.001) -> Bool {
        abs(lhs - rhs) <= tolerance
    }
    static func main() throws {
        // 27 英寸级别大屏：7 列、116pt 图标按图标尺寸约束单元宽度，剩余空间均分到左右留白。
        let large = GridColumnMetrics.resolve(viewportWidth: 2560, minimumInset: 153.6, columns: 7,
                                              preferredIconSize: 116, rowHeight: 249.2)
        try check(close(large.cellWidth, 232) && close(large.tileSize, 116) && large.spacing == 12,
                  "大屏单元格应按图标大小限制为 2 倍且保持图标原始尺寸")
        try check(close(large.gridWidth, 1696) && close(large.sideInset, 432),
                  "大屏网格应整体居中并扩大两侧留白")
        try check(close(large.gridWidth + large.sideInset * 2, 2560),
                  "网格与左右留白必须精确铺满视口")
        try check(large.sideInset > 153.6, "大屏左右留白必须大于最小边距")

        // 文件夹面板与根网格保持同一绝对留白。
        let folder = GridColumnMetrics.resolve(viewportWidth: 2240, minimumInset: 0, columns: 7,
                                               preferredIconSize: 116, rowHeight: 249.2)
        try check(close(folder.sideInset, 272) && close(folder.gridWidth, 1696),
                  "文件夹面板内网格应与根网格对齐")
        try check(close(folder.sideInset + 160, large.sideInset), "文件夹面板与根网格左右位置应一致")

        // 13 英寸级别小屏：宽度不足时收缩单元宽度，保留最小边距并完整显示所有列。
        let small = GridColumnMetrics.resolve(viewportWidth: 1440, minimumInset: 86.4, columns: 7,
                                              preferredIconSize: 116, rowHeight: 129.6)
        try check(close(small.sideInset, 86.4) && close(small.gridWidth, 1267.2),
                  "小屏应收缩网格以保留最小左右边距")
        try check(small.cellWidth < 171.2 && small.cellWidth > 170.7, "小屏单元宽度应收缩到可用宽度")
        try check(close(small.tileSize, 85.6), "行高不足时图标尺寸应继续按行高收缩")
        try check(small.tileSize <= small.cellWidth, "图标尺寸不得超过单元格宽度")
        try check(close(small.gridWidth + small.sideInset * 2, 1440), "小屏网格与留白必须精确铺满视口")

        // 超多列窄屏：仍保持单元与图标不溢出且留白非负。
        let narrow = GridColumnMetrics.resolve(viewportWidth: 800, minimumInset: 48, columns: 12,
                                               preferredIconSize: 116, rowHeight: 140)
        try check(close(narrow.sideInset, 48) && close(narrow.gridWidth, 704), "窄屏多列应保留最小边距并占满剩余空间")
        try check(narrow.tileSize <= narrow.cellWidth && narrow.tileSize > 0, "窄屏图标必须位于单元格内")

        // 行高受限时单元宽度按实际可用图标尺寸收缩，避免小图标配过宽单元。
        let short = GridColumnMetrics.resolve(viewportWidth: 2560, minimumInset: 153.6, columns: 7,
                                              preferredIconSize: 116, rowHeight: 100)
        try check(close(short.tileSize, 56) && close(short.cellWidth, 112), "低行高时图标和单元宽度应同步收缩")
        try check(close(short.gridWidth, 856) && close(short.sideInset, 852), "紧凑图标网格应居中")
        let zero = GridColumnMetrics.resolve(viewportWidth: 0, minimumInset: 12, columns: 12,
                                             preferredIconSize: 116, rowHeight: 100)
        try check(zero.sideInset >= 0 && zero.tileSize == 0 && zero.sideInset.isFinite, "零宽过渡布局不得出现负留白")

        // 顶部/底部垂直间距：隐藏程序坞后回收底部为程序坞预留的空间，并保持上下对称留白。
        try check(LauncherChromeMetrics.searchTop(fullscreen: true) == 42 && LauncherChromeMetrics.searchTop(fullscreen: false) == 24,
                  "全屏与窗口模式搜索栏顶部间距应保持原值")
        try check(LauncherChromeMetrics.controlsBottom(fullscreen: true, hideDock: true) == 42,
                  "全屏隐藏程序坞时底部控制栏应使用对称留白")
        try check(LauncherChromeMetrics.controlsBottom(fullscreen: true, hideDock: false) == 100,
                  "全屏显示程序坞时底部控制栏应为程序坞预留空间")
        try check(LauncherChromeMetrics.controlsBottom(fullscreen: false, hideDock: true) == 20
                  && LauncherChromeMetrics.controlsBottom(fullscreen: false, hideDock: false) == 20,
                  "窗口模式不受程序坞隐藏设置影响")
        try check(LauncherChromeMetrics.contentHeight(viewport: 1440, fullscreen: true, hideDock: true) == 1246,
                  "全屏隐藏程序坞后应释放 58pt 网格高度")
        try check(LauncherChromeMetrics.contentHeight(viewport: 1440, fullscreen: true, hideDock: false) == 1188,
                  "全屏显示程序坞时保持原网格高度")
        try check(LauncherChromeMetrics.contentHeight(viewport: 760, fullscreen: false, hideDock: true) == 606,
                  "窗口模式网格高度不变")
        print("PASS: large/small/narrow horizontal grid metrics, folder alignment, centered margins and fullscreen chrome spacing with hidden or visible Dock")
    }
}
