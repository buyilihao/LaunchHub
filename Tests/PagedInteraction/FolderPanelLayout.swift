import CoreGraphics

extension PagedInteractionChecks {
    @MainActor static func folderPanelLayout() throws {
        let size = CGSize(width: 2560, height: 1400)
        let five = FolderPanelGeometry.layout(size: size, pageCounts: [5], columns: 7, rows: 5, iconSize: 116)
        try check(five.columns == 7, "少量图标的文件夹也必须保留完整列数")
        try check(five.bounds.width > size.width * 0.65, "文件夹面板应按完整网格宽度铺开，不随项目数量收窄")
        try check(abs(five.bounds.midX - size.width / 2) < 0.001, "文件夹面板必须水平居中")
        let metrics = GridColumnMetrics.resolve(viewportWidth: five.bounds.width, minimumInset: 0,
                                                columns: five.columns, preferredIconSize: 116, rowHeight: five.rowHeight)
        try check(abs(metrics.gridWidth + metrics.sideInset * 2 - five.bounds.width) < 0.001 && metrics.sideInset > 0,
                  "文件夹面板内的完整列网格必须保留两侧对称的窄边距")
        let firstCenter = metrics.sideInset + metrics.cellWidth / 2
        let lastCenter = five.bounds.width - metrics.sideInset - metrics.cellWidth / 2
        try check(abs((firstCenter + lastCenter) / 2 - five.bounds.width / 2) < 0.001,
                  "首尾图标中心必须关于面板中线对称")
        try check(firstCenter < five.bounds.width * 0.2, "少量图标应从面板左侧开始排列而不是整体居中")
        let three = FolderPanelGeometry.layout(size: size, pageCounts: [3], columns: 7, rows: 5, iconSize: 116)
        try check(three.columns == 7 && near(three.bounds.width, five.bounds.width), "更少图标时列数与面板宽度保持不变")
        let full = FolderPanelGeometry.layout(size: size, pageCounts: [35], columns: 7, rows: 5, iconSize: 116)
        try check(full.columns == 7 && full.bounds.width <= size.width * 0.875 + 0.001, "满列文件夹保持配置列数且不超最大宽度")
        try check(near(full.bounds.width, five.bounds.width), "不同项目数量的文件夹面板宽度保持一致")
        try check(five.bounds.height >= 2.5 * 116 - 0.001 && five.bounds.height > five.rowHeight,
                  "单行文件夹面板应保留充足上下留白")
        let mixed = FolderPanelGeometry.layout(size: size, pageCounts: [12, 5], columns: 7, rows: 5, iconSize: 116)
        let onlyBusiest = FolderPanelGeometry.layout(size: size, pageCounts: [12], columns: 7, rows: 5, iconSize: 116)
        try check(mixed == onlyBusiest, "多页文件夹的面板应按最满一页确定尺寸，翻页时不跳动")
        print("PASS: fixed full-column folder panel, left-aligned icons, symmetric narrow padding, single-row breathing room and stable multi-page sizing")
    }

    private static func near(_ lhs: CGFloat, _ rhs: CGFloat) -> Bool {
        abs(lhs - rhs) <= 0.001
    }
}
