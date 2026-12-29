// 单个应用/文件夹图块视图：承载图标渲染、悬停高亮、内联重命名、卸载抖动与拖拽插槽提示。
// 借助 Equatable 剪枝与局部 TileHover 隔离高频指针事件，避免跨图标移动触发整页重绘。

import SwiftUI

/// 拖拽重排悬停时图块左右两侧的插入线指示方向。
enum TileDropEdge: Equatable {
    case none, before, after
}

/// 将悬停状态隔离在单个图块内部，指针掠过图标时不会令整页失效重绘。
private struct TileHover<Content: View>: View, Equatable {
    let renderState: TileRenderState
    @State private var hovered = false
    @ViewBuilder let content: (Bool) -> Content
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.renderState == rhs.renderState }
    var body: some View { content(hovered).onHover { hovered = $0 } }
}
/// 启动台网格图块，基于 TileRenderState 实现等值剪枝，并向父坐标空间上报命中区域与单元框几何。
struct LauncherTile: View, Equatable {
    let store: Store
    let renderState: TileRenderState
    let artwork: NSImage
    let height: Double
    let reorderOffset: CGSize
    let dropEdge: TileDropEdge
    let measureCellFrame: Bool
    let usesArtworkImage: Bool
    let isReady: () -> Bool
    let onRename: () -> Void
    private var id: String { renderState.id }
    private var size: CGFloat { renderState.size }
    private var focused: Bool { renderState.focused }
    private var frameSpace: AnyHashable { renderState.frameSpace }
    private var motionVisible: Bool { renderState.motionVisible }
    private var reduceMotion: Bool { renderState.reduceMotion }

    @ViewBuilder private var folderArtwork: some View {
        if #available(macOS 26.0, *), !usesArtworkImage {
            FolderGlassTile(icons: store.folderPreviewIcons(id), size: size)
        } else {
            Image(nsImage: artwork)
                .resizable().scaledToFit().frame(width: size, height: size)
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.renderState == rhs.renderState &&
        lhs.height == rhs.height &&
        lhs.reorderOffset == rhs.reorderOffset &&
        lhs.dropEdge == rhs.dropEdge &&
        lhs.measureCellFrame == rhs.measureCellFrame &&
        lhs.usesArtworkImage == rhs.usesArtworkImage
    }

    var body: some View {
        TileHover(renderState: renderState) { hovered in
        VStack(spacing: 10) {
            Group {
                if let app = renderState.app {
                    UninstallIcon(app: app, name: renderState.name, size: size, active: renderState.uninstall, motionVisible: motionVisible, frameSpace: frameSpace) {
                        if isReady() { store.trash(id) }
                    }
                } else {
                    folderArtwork
                }
            }
            .overlay {
                if renderState.dropTarget {
                    RoundedRectangle(cornerRadius: size * 0.23)
                        .stroke(.white.opacity(0.35), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(renderState.dropTarget ? FolderDropAppearance.hoverScale : 1)
            .animation(reduceMotion ? nil : FolderDropAppearance.hoverAnimation, value: renderState.dropTarget)
            .background {
                if focused || hovered {
                    RoundedRectangle(cornerRadius: (size + 12) * 0.24)
                        .fill(.black.opacity(focused ? 0.28 : 0.12))
                        .frame(width: size + 12, height: size + 12).allowsHitTesting(false)
                }
            }
            if renderState.renamingApp {
                AppNameEditor(name: renderState.name) { store.finishApplicationRename(id, value: $0) }
                    .frame(width: 160, height: 24)
            } else if renderState.renamingFolder {
                AppNameEditor(name: renderState.name, label: "文件夹名称") { store.finishFolderRename(id, value: $0) }
                    .frame(width: 160, height: 24)
            } else if !renderState.hideNames { Text(renderState.name).font(.system(size: 13, weight: .medium)).lineLimit(1).shadow(color: .black.opacity(0.8), radius: 3, y: 1) }
        }.opacity(renderState.hidden ? 0 : 1)
            .background(GeometryReader { proxy in Color.clear.preference(key: TileFrames.self, value: [id: TileHitArea(bounds: proxy.frame(in: .named(frameSpace)), iconSize: size)]) })
            .contentShape(TileHitShape(iconSize: size))

            .accessibilityElement(children: renderState.renamingApp || renderState.renamingFolder || renderState.uninstall ? .contain : .ignore).accessibilityLabel(renderState.name).accessibilityAddTraits(.isButton).accessibilityAction { if isReady() { store.activate(id) } }
            .accessibilityValue(focused ? "键盘选中" : renderState.selected ? "已选择" : "")

            .contextMenu {
                LauncherTileMenu(store: store, state: renderState, onRename: onRename)
            }
        }
        .equatable()
        .frame(maxWidth: .infinity).frame(height: height)
        .background {
            if measureCellFrame {
                GeometryReader { proxy in Color.clear.preference(key: CellFrames.self, value: [id: proxy.frame(in: .named(frameSpace))]) }
            }
        }
        .background {
            if renderState.selected {
                RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.22)).padding(6).allowsHitTesting(false)
            }
        }
            .overlay {
                switch dropEdge {
                case .none: EmptyView()
                case .before:
                    HStack { Capsule().fill(Color.accentColor).frame(width: 3); Spacer() }.padding(.vertical, 15).allowsHitTesting(false)
                case .after:
                    HStack { Spacer(); Capsule().fill(Color.accentColor).frame(width: 3) }.padding(.vertical, 15).allowsHitTesting(false)
                }
            }
        // 仅在渲染层应用重排让位偏移而不改动布局几何，确保动画期间槽位坐标稳定。
        .modifier(RenderTranslation(offset: reorderOffset).ignoredByLayout())
        .animation(reduceMotion ? nil : ReorderAppearance.animation, value: reorderOffset)
    }
}

/// 文件夹实时液态玻璃图块：保持与缓存位图一致的 80% 玻璃边界及 3×3 缩略图槽位。
@available(macOS 26.0, *)
private struct FolderGlassTile: View {
    let icons: [NSImage]
    let size: CGFloat

    var body: some View {
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        ZStack {
            Color.clear.frame(width: size, height: size)
            ForEach(Array(icons.enumerated()), id: \.offset) { index, icon in
                let frame = AppArtwork.thumbnailFrame(index: index, in: bounds)
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
            }
        }
        .frame(width: size, height: size)
        .glassEffect(.regular, in: FolderGlassShape())
    }
}
