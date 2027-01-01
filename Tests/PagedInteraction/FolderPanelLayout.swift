import CoreGraphics

extension PagedInteractionChecks {
    @MainActor static func folderPanelLayout() throws {
        let size = CGSize(width: 2560, height: 1400)
        let five = FolderPanelGeometry.layout(size: size, pageCounts: [5], columns: 7, rows: 5, iconSize: 116)
        try check(five.columns == 5, "5 图标文件夹应按内容收紧为 5 列")
        try check(five.bounds.width < size.width * 0.875, "5 图标文件夹面板应收窄宽度，避免大片空白")
        try check(abs(five.bounds.midX - size.width / 2) < 0.001, "文件夹面板必须水平居中")
        let metrics = GridColumnMetrics.resolve(viewportWidth: five.bounds.width, minimumInset: 0,
                                                columns: five.columns, preferredIconSize: 116, rowHeight: five.rowHeight)
        try check(abs(metrics.gridWidth + metrics.sideInset * 2 - five.bounds.width) < 0.001 && metrics.sideInset > 0,
                  "自适应面板内的图标网格必须居中并保留对称边距")
        let firstCenter = metrics.sideInset + metrics.cellWidth / 2
        let lastCenter = five.bounds.width - metrics.sideInset - metrics.cellWidth / 2
        try check(abs((firstCenter + lastCenter) / 2 - five.bounds.width / 2) < 0.001,
                  "首尾图标中心必须关于面板中线对称")
        let three = FolderPanelGeometry.layout(size: size, pageCounts: [3], columns: 7, rows: 5, iconSize: 116)
        try check(three.columns == 3 && three.bounds.width < five.bounds.width, "更少图标时列数与面板宽度继续收紧")
        let full = FolderPanelGeometry.layout(size: size, pageCounts: [35], columns: 7, rows: 5, iconSize: 116)
        try check(full.columns == 7 && full.bounds.width <= size.width * 0.875 + 0.001, "满列文件夹保持配置列数且不超最大宽度")
        let mixed = FolderPanelGeometry.layout(size: size, pageCounts: [12, 5], columns: 7, rows: 5, iconSize: 116)
        let onlyBusiest = FolderPanelGeometry.layout(size: size, pageCounts: [12], columns: 7, rows: 5, iconSize: 116)
        try check(mixed == onlyBusiest, "多页文件夹的面板应按最满一页确定尺寸，翻页时不跳动")
        print("PASS: adaptive folder panel columns, centered symmetric grid, bounded width and stable multi-page sizing")
    }
}
