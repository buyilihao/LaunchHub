// 文件夹展开面板视图与几何计算：提供居中圆角容器、可内联编辑的标题及内部网格插槽。
// 面板自身定义独立 "launcher" 坐标空间，使子视图在展开动画期间也能测量稳态坐标。

import SwiftUI

/// 根据视口尺寸、项目数量及行列配置计算文件夹面板的稳态矩形边界。
enum FolderPanelGeometry {
    static func bounds(size: CGSize, count: Int, columns: Int, rows: Int) -> CGRect {
        let rowHeight = max(70, (size.height - 260) / Double(rows))
        let rowCount = max(1, Int(ceil(Double(count) / Double(columns))))
        let height = min(max(70, size.height - 260), Double(rowCount) * rowHeight + 12)
        return CGRect(x: size.width * 0.0625, y: size.height / 2 - 8 - height / 2,
                      width: size.width * 0.875, height: height)
    }
}

/// 文件夹展开态容器视图，承载标题重命名、内部网格内容、点击空白提交编辑及底部页码控件。
struct LauncherFolderPanel<Grid: View, Controls: View>: View {
    let size: CGSize
    let snapshot: GridPresentation
    let columns: Int
    let rows: Int
    let renaming: Bool
    let showControls: Bool
    let onStartRename: () -> Void
    let onFinishRename: (String?) -> Void
    @ViewBuilder let gridContent: (Double) -> Grid
    @ViewBuilder let controls: () -> Controls

    var body: some View {
        let rowHeight = max(70, (size.height - 260) / Double(rows))
        let panelHeight = FolderPanelGeometry.bounds(size: size, count: snapshot.currentItems.count,
                                                    columns: columns, rows: rows).height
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
            .padding(.vertical, 6)
            .frame(width: size.width * 0.875, height: panelHeight)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: FolderPanelBounds.self, value: proxy.frame(in: .named("launcher")))
            })
            .contentShape(RoundedRectangle(cornerRadius: 38))
            .onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) }
            .background {
                RoundedRectangle(cornerRadius: 38).fill(.white.opacity(0.16))
                    .overlay(RoundedRectangle(cornerRadius: 38).stroke(.white.opacity(0.18)))
                    .contentShape(RoundedRectangle(cornerRadius: 38)).onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) }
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
}
