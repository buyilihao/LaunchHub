// 启动台外围 UI 控件：顶部搜索栏（含主菜单入口）与底部控制栏（页码指示器 / 多选操作条）。
// 分页按钮会向 "launcher" 坐标空间上报 PageFrames，以支持拖拽图标悬停翻页。

import SwiftUI

/// 顶部胶囊搜索框与主菜单按钮；非活跃转场快照会隐藏无障碍曝光。
struct LauncherSearchBar: View {
    @ObservedObject var store: Store
    let searchFocus: SearchFieldFocusController
    let isActive: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.85))
            LauncherSearchField(text: $store.query, focus: searchFocus, onSubmit: { store.activateKeyboardTarget() })
                .frame(maxWidth: .infinity, alignment: .leading)
            if !store.query.isEmpty {
                Button {
                    store.query = ""
                    searchFocus.request(true)
                } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
            }
            Menu { LauncherMainMenu(store: store) } label: {
                Image(systemName: "ellipsis")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 15, height: 15)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .liquidGlass(in: Circle(), interactive: true)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("主菜单")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(width: 290, height: LauncherChromeMetrics.searchHeight)
        .background(.white.opacity(0.10), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.22)))
        .launcherControl()
        .accessibilityHidden(!isActive)
        .padding(.top, LauncherChromeMetrics.searchTop)
        .padding(.bottom, LauncherChromeMetrics.searchBottom)
    }
}

/// 底部控制区：有选区时显示批量操作按钮，否则在多页分页模式下显示页码圆点并上报几何边界。
struct LauncherPageControls: View {
    @ObservedObject var store: Store
    let snapshot: GridPresentation

    var body: some View {
        HStack(spacing: store.selection.isEmpty ? 0 : 14) {
            if !store.selection.isEmpty {
                Text("已选 \(store.selection.count) 项").font(.caption)
                Button("新建文件夹") { store.groupSelection() }
                    .disabled(store.selection.contains { store.apps[$0] == nil })
                Button("隐藏") { store.hideApplications(store.selection) }
                    .disabled(!store.selection.contains { store.apps[$0] != nil })
                Button("取消") { store.selection = [] }
            } else if !snapshot.identity.scrolling && snapshot.pageCount > 1 {
                ForEach(0..<snapshot.pageCount, id: \.self) { page in
                    Button { if store.page != page { store.page = page } } label: {
                        Circle().fill(.white.opacity(page == snapshot.page ? 1 : 0.3))
                            .frame(width: 8, height: 8)
                            .frame(width: 20, height: 32)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("第 \(page + 1) 页")
                    .accessibilityValue(page == snapshot.page ? "当前页" : "")
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: PageFrames.self, value: [page: proxy.frame(in: .named("launcher"))])
                    })
                }
            }
        }
        .buttonStyle(.plain)
        .frame(height: LauncherChromeMetrics.controlsHeight)
        .launcherControl()
    }
}
