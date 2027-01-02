// 文件夹展开面板视图与几何计算：提供居中圆角容器、可内联编辑的标题及内部网格插槽。
// 面板自身定义独立 "launcher" 坐标空间，使子视图在展开动画期间也能测量稳态坐标。

import SwiftUI

/// 文件夹面板布局：按完整列数铺开宽度并从左侧起始排列图标，不随项目数量收窄或居中网格。
struct FolderPanelLayout: Equatable {
    let bounds: CGRect
    let columns: Int
    let rowHeight: Double
}

enum FolderPanelGeometry {
    static func layout(size: CGSize, pageCounts: [Int], columns: Int, rows: Int, iconSize: Double) -> FolderPanelLayout {
        let safeColumns = max(1, columns)
        let safeRows = max(1, rows)
        let maxItems = max(1, pageCounts.max() ?? 0)
        let rowHeight = max(70, (Double(size.height) - 260) / Double(safeRows))
        let rowCount = max(1, (maxItems + safeColumns - 1) / safeColumns)
        let maxHeight = max(70, Double(size.height) - 260)

        let heightFitted = min(max(0, iconSize),
                               max(Double(GridColumnMetrics.minimumTileSize),
                                   rowHeight - Double(GridColumnMetrics.labelReserve)))
        let cellWidth = CGFloat(heightFitted * Double(GridColumnMetrics.maxCellWidthRatio))
        let spacing = GridColumnMetrics.fixedSpacing
        let gridWidth = CGFloat(safeColumns) * cellWidth + CGFloat(safeColumns - 1) * spacing
        // 两侧留出呼吸空间，使面板维持接近原生启动台的完整比例，同时网格仍与根页面列对齐。
        let horizontalPadding = max(16, CGFloat(heightFitted) * 0.45)
        // 单行文件夹保留充足的上下留白，使面板接近原生启动台的展开比例。
        let contentHeight = Double(rowCount) * rowHeight + 12
        let minimumSingleRowHeight = max(rowHeight + 12, Double(heightFitted) * 2.5)
        let height = min(maxHeight, max(contentHeight, minimumSingleRowHeight))
        let maxWidth = max(0, Double(size.width) * 0.875)
        let width = min(CGFloat(maxWidth), gridWidth + horizontalPadding * 2)
        let bounds = CGRect(x: (size.width - width) / 2, y: size.height / 2 - 8 - CGFloat(height) / 2,
                            width: width, height: CGFloat(height))
        return FolderPanelLayout(bounds: bounds, columns: safeColumns, rowHeight: rowHeight)
    }
}

/// 文件夹展开态容器视图，承载标题重命名、内部网格内容、点击空白提交编辑及底部页码控件。
struct LauncherFolderPanel<Grid: View, Controls: View>: View {
    let size: CGSize
    let snapshot: GridPresentation
    let layout: FolderPanelLayout
    let panelBlurImage: NSImage?
    let dimming: Double
    let renaming: Bool
    let showControls: Bool
    let onStartRename: () -> Void
    let onFinishRename: (String?) -> Void
    @ViewBuilder let gridContent: (Double) -> Grid
    @ViewBuilder let controls: () -> Controls

    var body: some View {
        let bounds = layout.bounds
        let rowHeight = layout.rowHeight
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        let maxItems = max(snapshot.pages.map(\.count).max() ?? 0, snapshot.currentItems.count)
        let rowCount = max(1, (maxItems + layout.columns - 1) / layout.columns)
        let gridHeight = min(CGFloat(rowCount) * CGFloat(rowHeight), bounds.height - 12)
        return VStack(spacing: 22) {
            // 将标题保留在容器自身的布局与命中测试边界之内。
            Group {
                if renaming {
                    AppNameEditor(name: snapshot.title, label: "文件夹名称", fontSize: 24, onFinish: onFinishRename)
                        .frame(width: min(400, size.width * 0.6))
                } else {
                    Button(action: onStartRename) {
                        Text(snapshot.title).font(.system(size: 24)).lineLimit(1)
                    }.buttonStyle(.plain).accessibilityLabel("重命名文件夹：" + snapshot.title)
                }
            }.frame(height: 34).launcherControl()
            gridContent(rowHeight)
            .frame(height: gridHeight)
            .padding(.vertical, 6)
            .frame(width: bounds.width, height: bounds.height, alignment: .bottom)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: FolderPanelBounds.self, value: proxy.frame(in: .named("launcher")))
            })
            .contentShape(shape)
            .onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) }
            .background {
                // 面板内部叠加比背景稍强的预虚化壁纸，再覆盖轻薄磨砂填充与柔和描边。
                shape
                    .fill(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.10)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(
                        shape.fill(LinearGradient(colors: [.white.opacity(0.10), .clear],
                                                  startPoint: .top, endPoint: .center))
                    )
                    .overlay(
                        shape.strokeBorder(LinearGradient(stops: [
                            .init(color: .white.opacity(0.42), location: 0),
                            .init(color: .white.opacity(0.12), location: 0.10),
                            .init(color: .white.opacity(0.12), location: 0.55),
                            .init(color: .white.opacity(0.24), location: 1)
                        ], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    )
                    .background { panelBackdrop(shape: shape, bounds: bounds) }
                    .shadow(color: .black.opacity(0.24), radius: 30, x: 0, y: 16)
                    .contentShape(shape).onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) }
            }
            .overlay(alignment: .bottom) {
                if showControls { controls().offset(y: 50) }
            }
        }
        // 计入标题高度但不移动现有面板与图标槽位的视觉位置。
        .position(x: size.width / 2, y: size.height / 2 - 8 - 28)
        // 此全视口坐标空间随面板一起变换；子视图据此测量最终布局坐标，不受外层动画变换影响。
        .coordinateSpace(name: "launcher")
    }

    /// 与全窗口坐标对齐的加强模糊壁纸，仅显示在面板圆角轮廓内；展开/收起时随面板图层一起变换。
    @ViewBuilder private func panelBackdrop(shape: RoundedRectangle, bounds: CGRect) -> some View {
        if let panelBlurImage {
            Color.clear
                .overlay(alignment: .topLeading) {
                    Image(nsImage: panelBlurImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .offset(x: -bounds.minX, y: -bounds.minY)
                }
                .overlay(Color.black.opacity(dimming))
                .clipShape(shape)
        }
    }
}
