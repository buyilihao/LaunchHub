// 启动台主视图：组装背景、根网格/文件夹面板转场、交互层、拖拽飞行动画及设置/卸载弹窗。
// 与原生事件交互面（InteractionSurface）共享未缩放的 "launcher" 坐标空间，确保动画不污染命中区域。

import SwiftUI
import AppKit

/// 启动台顶层 SwiftUI 容器，统一协调展示快照、焦点状态、分页/滚动网格与拖拽落位动画。
struct LauncherView: View {
    @ObservedObject var store: Store
    @State private var searchFocus = SearchFieldFocusController()
    @State var dropFlight: FolderDropFlight?
    @State var reorderFlight: ReorderDropFlight?
    // 仅已提交的落位才会移动网格；悬停阶段保持目标静止并显示插入标记，避免靠近文件夹时将其推开。
    @State var reorderOffsets: [String: CGSize] = [:]
    // 通过 @State 持有非发布引用对象，避免指针移动与几何更新触发整棵视图树重建。
    @State private var marqueeVisual = MarqueeVisualState()
    @State var hitGeometry = LauncherHitGeometry()
    @State var interactionGate = GridInteractionGate()
    @StateObject private var runningApplications = RunningApplications(presented: false)
    @StateObject private var wallpaper = BlurredWallpaperController()
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    init(store: Store) {
        self.store = store
    }

    var displayedPages: [[String]] { dropFlight?.pages ?? reorderFlight?.pages ?? store.displayedPages }
    var pages: Int { max(1, displayedPages.count) }
    var presentation: GridPresentation { GridPresentation(store: store, pages: dropFlight?.pages ?? reorderFlight?.pages, page: dropFlight?.page ?? reorderFlight?.page) }
    var interactionIdentity: GridInteractionIdentity { GridInteractionIdentity(store: store) }

    var body: some View {
        let currentPresentation = presentation
        let _ = hitGeometry.setActive(folder: currentPresentation.folder != nil,
                                      scrolling: currentPresentation.identity.scrolling,
                                      recordRootTiles: store.openFolder == nil && store.query.isEmpty)
        return GeometryReader { geometry in
            ZStack {
                LauncherBackgroundView(screen: store.presentationScreen,
                                       presented: store.presented, dimming: store.dimming,
                                       store: store, wallpaper: wallpaper)
                FolderMotion(target: currentPresentation, sourceFrame: { hitGeometry.rootTiles[$0] },
                             animate: !reduceMotion && store.presented, presented: store.presented,
                             reduceMotion: reduceMotion, managePresentation: true,
                             rasterizeDuringMotion: !store.uninstallMode,
                             gate: interactionGate,
                             hitGeometry: hitGeometry,
                             contentToken: contentToken(for:motionVisible:),
                             collapsedTransform: folderCollapsedTransform) { snapshot, _, motionVisible in
                    let effectiveMotion = store.uninstallMode && !reduceMotion ? motionVisible : true
                    let gridToken = LayerContentToken(contentToken(for: snapshot, motionVisible: effectiveMotion))
                    Group {
                        if let id = snapshot.folder {
                            folderPanel(id, size: geometry.size, snapshot: snapshot,
                                        motionVisible: effectiveMotion, contentToken: gridToken)
                                .zIndex(1)
                        } else {
                            rootContent(size: geometry.size, snapshot: snapshot,
                                        motionVisible: effectiveMotion, contentToken: gridToken)
                        }
                    }
                    .allowsHitTesting(snapshot.identity == interactionIdentity)
                }
                // 所有测量的几何信息与原生事件接收者共享此未缩放空间，外层出场变换不会扰动它。
                .coordinateSpace(name: "launcher")
                .overlay { interactionOverlay }
                .overlay(alignment: .leading) { pageEdge(-1) }
                .overlay(alignment: .trailing) { pageEdge(1) }
            }
            .foregroundStyle(.white).preferredColorScheme(.dark)
            .contextMenu { LauncherMainMenu(store: store) }
            .onAppear { searchFocus.request(store.openFolder == nil) }
            .onReceive(store.$presented.removeDuplicates()) { runningApplications.setPresented($0) }
            .onChange(of: store.presented, initial: true) { _, visible in
                if !visible { finishDropPresentation() }
            }
            .onChange(of: store.openFolder) { _, _ in finishDropPresentation() }
            .onChange(of: store.query) { _, _ in finishDropPresentation() }
            .onChange(of: store.page) { _, _ in
                if reorderFlight == nil { resetReorderOffsets() }
            }
            .onChange(of: reduceMotion) { _, reduced in if reduced { finishDropPresentation() } }
            .onChange(of: runningApplications.failure, initial: true) { _, failure in
                if let failure { store.error = failure.localizedDescription }
            }
            .onChange(of: interactionIdentity, initial: true) { _, identity in
                if identity.scrolling {
                    let revision = interactionGate.beginPage(identity)
                    interactionGate.completePage(revision, identity: identity)
                }
            }
            .onChange(of: store.openFolder) { _, folder in if folder != nil { searchFocus.request(false) } }
            .onReceive(interactionGate.$containerReady.removeDuplicates()) { ready in
                if ready && store.presented && store.openFolder == nil && !store.settings && !store.isRenaming {
                    searchFocus.request(true)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .launcherShown)) { _ in
                searchFocus.request(store.openFolder == nil)
                store.cancelDrag()
            }
            .onExitCommand { store.handleEscape() }
            .sheet(item: $store.uninstallRequest) { request in UninstallView(store: store, path: request.id) }
            // 必须等 AppKit 完成设置 sheet 的卸载后，再修改父窗口的 style mask 或应用激活策略。
            .sheet(isPresented: $store.settings, onDismiss: finishSettings) { SettingsView(store: store) }
            .sheet(isPresented: $store.reorganizing) { ReorganizeView(store: store, displayed: store.arrangementDisplayed, currentPage: store.arrangementPage) }
            .alert("操作失败", isPresented: Binding(get: { store.error != nil && !store.settings }, set: { if !$0 && !store.settings { store.error = nil } })) {
                Button("好") { store.error = nil }
            } message: { Text(store.error ?? "") }
        }
    }


    /// 汇总根网格/文件夹面板渲染所依赖的状态；令牌未变时 LayerMotionBridge 不重建宿主子树。
    private func contentToken(for snapshot: GridPresentation, motionVisible: Bool) -> GridContentToken {
        let trackedMotion = store.uninstallMode && !reduceMotion ? motionVisible : true
        return GridContentToken(snapshot: snapshot, motionVisible: trackedMotion,
            presented: store.presented, uninstallMode: store.uninstallMode,
            showingInformation: store.showingInformation,
            renamingApp: store.renamingApp, renamingFolder: store.renamingFolder,
            folderRenameAllowed: store.renamingFolder == nil || store.openFolder == nil,
            reduceMotion: reduceMotion, layout: store.layout, appsRevision: store.appsRevision,
            selection: store.selection, dragging: store.dragging, dropIntent: store.dropIntent,
            dropFlight: .init(id: dropFlight?.id, folder: dropFlight?.folder,
                              moving: dropFlight?.moving ?? [],
                              preview: dropFlight.map { ObjectIdentifier($0.preview) }),
            reorderFlight: .init(id: reorderFlight?.id, folder: nil,
                                 moving: reorderFlight?.moving ?? [], preview: nil),
            reorderOffsets: reorderOffsets,
            running: snapshot.items.map { runningApplications.application(at: $0).map { ObjectIdentifier($0) } },
            panelBlur: snapshot.folder == nil ? nil : wallpaper.folderImage.map { ObjectIdentifier($0) })
    }

    private func rootContent(size: CGSize, snapshot: GridPresentation, motionVisible: Bool,
                             contentToken: LayerContentToken) -> some View {
        VStack(spacing: 0) {
            LauncherSearchBar(store: store, searchFocus: searchFocus, isActive: snapshot.identity == interactionIdentity)
            if store.scanning && store.apps.isEmpty {
                Spacer(); ProgressView("正在读取应用…"); Spacer()
            } else if snapshot.items.isEmpty {
                Spacer()
                Text(snapshot.identity.query.isEmpty ? "暂无应用" : "没有匹配的应用").foregroundStyle(.white.opacity(0.65))
                Spacer()
            } else if snapshot.identity.scrolling {
                scrollingGrid(rowHeight: scrollingRowHeight(size: size),
                              minimumInsetRatio: 0.06,
                              ids: snapshot.currentItems, focused: snapshot.focused, motionVisible: motionVisible)
            } else {
                pagedGrid(horizontalInset: size.width * 0.06, snapshot: snapshot,
                          motionVisible: motionVisible, contentToken: contentToken)
            }
            LauncherPageControls(store: store, snapshot: snapshot)
                .accessibilityHidden(snapshot.identity != interactionIdentity)
                .padding(.top, LauncherChromeMetrics.controlsTop)
                .padding(.bottom, LauncherChromeMetrics.controlsBottom(hideDock: store.layout.hideDock))
        }
        .frame(maxWidth: .infinity)
        // 在 FolderMotion 缩放根图层之前测量静止网格；动画过程不应发布新的命中区域。
        .coordinateSpace(name: "launcher")
    }

    func scrollingRowHeight(size: CGSize) -> Double {
        let contentHeight = Double(LauncherChromeMetrics.contentHeight(
            viewport: size.height, hideDock: store.layout.hideDock))
        return max(125, contentHeight / Double(store.layout.rows))
    }

    /// 叠加原生指针交互面、拖拽预览、文件夹/重排落位飞行动画以及框选遮罩。
    @ViewBuilder private var interactionOverlay: some View {
        InteractionSurface(store: store, geometry: hitGeometry, pageCount: pages,
            identity: interactionIdentity, gate: interactionGate,
            onMarquee: { marqueeVisual.update($0) }, onFolderDrop: animateFolderDrop, onReorderDrop: animateReorderDrop,
            reorderOffsets: reorderOffsets,
            onBackgroundClick: {
                if store.uninstallMode { store.endUninstallMode() }
                else if store.openFolder != nil { closeFolder() }
                else { store.dismiss?() }
            }).allowsHitTesting(false)
        if let id = store.dragging.first {
            DragPreview(visual: store.dragVisual, image: store.apps[id]?.icon ?? store.folderIcon(id), size: store.dragIconSize)
        }
        if let flight = dropFlight {
            FolderDropFlightView(flight: flight) {
                guard dropFlight?.id == flight.id else { return }
                withAnimation(FolderDropAppearance.settleAnimation, completionCriteria: .removed) {
                    dropFlight = nil
                } completion: { interactionGate.completeContainer(flight.revision) }
            }.id(flight.id).transition(.identity)
        }
        if let flight = reorderFlight {
            ReorderDropFlightView(flight: flight) {
                guard reorderFlight?.id == flight.id else { return }
                finishReorderPresentation()
            }.id(flight.id).transition(.identity)
        }
        MarqueeOverlay(visual: marqueeVisual)
    }

    func finishSettings() {
        store.onAppearanceChanged?()
        // 修改 NSWindow 的 style mask 可能替换原生 first responder；
        // 先重置 SwiftUI 焦点绑定，再异步请求搜索框重新获焦。
        searchFocus.request(false)
        DispatchQueue.main.async {
            if store.presented && store.openFolder == nil && !store.settings && !store.isRenaming {
                searchFocus.request(true)
            }
        }
    }

    /// 按完整列数铺开固定宽度面板，图标从左侧起始排列；多页文件夹以最满一页确定稳定尺寸。
    func folderLayout(size: CGSize, snapshot: GridPresentation) -> FolderPanelLayout {
        FolderPanelGeometry.layout(size: size, pageCounts: snapshot.pages.map(\.count),
                                   columns: store.layout.columns, rows: store.layout.rows,
                                   iconSize: store.iconSize)
    }

    /// 计算文件夹从源图标槽位展开前的收起态仿射变换。
    func folderCollapsedTransform(_ snapshot: GridPresentation, source: CGRect?, size: CGSize) -> CGAffineTransform {
        guard let source else { return .identity }
        let destination = folderLayout(size: size, snapshot: snapshot).bounds
        return FolderPanelTransform.transform(progress: 0, source: source, destination: destination, size: size)
    }

    func folderPanel(_ id: String, size: CGSize, snapshot: GridPresentation, motionVisible: Bool,
                     contentToken: LayerContentToken) -> some View {
        let isActive = snapshot.identity == interactionIdentity
        let layout = folderLayout(size: size, snapshot: snapshot)
        return LauncherFolderPanel(size: size, snapshot: snapshot, layout: layout,
                                   panelBlurImage: wallpaper.folderImage, dimming: store.dimming,
                                   renaming: isActive && store.renamingFolder == id,
                                   showControls: snapshot.pageCount > 1 || (isActive && !store.selection.isEmpty),
                                   onStartRename: { store.rename(id) },
                                   onFinishRename: { store.finishFolderRename(id, value: $0) }) { rowHeight in
            if snapshot.identity.scrolling {
                scrollingGrid(rowHeight: rowHeight, minimumInsetRatio: 0,
                              ids: snapshot.currentItems, focused: snapshot.focused, motionVisible: motionVisible,
                              columns: layout.columns)
            } else { pagedGrid(horizontalInset: 0, rowHeight: rowHeight, snapshot: snapshot,
                               motionVisible: motionVisible, contentToken: contentToken,
                               columns: layout.columns) }
        } controls: { LauncherPageControls(store: store, snapshot: snapshot) }
    }

    func closeFolder() {
        // 在切换回根网格前先结束原生文本框编辑；其 delegate 会在下一轮主队列提交名称。
        NSApp.keyWindow?.makeFirstResponder(nil)
        DispatchQueue.main.async { store.closeFolder() }
    }

    var gridBoundsReader: some View {
        GeometryReader { proxy in Color.clear.preference(key: GridViewportBounds.self, value: proxy.frame(in: .named("launcher"))) }
    }

    @ViewBuilder func pageEdge(_ direction: Int) -> some View {
        let next = store.page + direction
        if store.canDrop && !store.layout.scrolling && next >= 0 && next < pages {
            Rectangle().fill(.white.opacity(0.04)).frame(width: 32)
                .overlay(Image(systemName: direction < 0 ? "chevron.left" : "chevron.right").foregroundStyle(.white.opacity(0.6)))
                .allowsHitTesting(false)
        }
    }

    func pagedGrid(horizontalInset: Double, rowHeight: Double? = nil, snapshot: GridPresentation,
                   motionVisible: Bool, contentToken: LayerContentToken, columns: Int? = nil) -> some View {
        LauncherPageGrid(snapshot: snapshot, horizontalInset: horizontalInset, rowHeight: rowHeight,
            iconSize: store.iconSize, columns: columns ?? store.layout.columns, rows: store.layout.rows, presented: store.presented, reduceMotion: reduceMotion,
            motionVisible: motionVisible, rasterizeDuringMotion: !store.uninstallMode, interactionIdentity: interactionIdentity,
            interactionGate: interactionGate, hitGeometry: hitGeometry, contentToken: contentToken,
            isCurrent: { $0 == GridInteractionIdentity(store: store) }) { metrics, height, ids, focused, space, visible in
                pageGrid(metrics: metrics, height: height, ids: ids, focused: focused, frameSpace: space, motionVisible: visible)
            }
    }

    func scrollingGrid(rowHeight: Double, minimumInsetRatio: Double, ids: [String], focused: String?,
                       frameSpace: AnyHashable = "launcher", motionVisible: Bool, columns: Int? = nil) -> some View {
        GeometryReader { proxy in
            let viewportWidth = proxy.size.width
            let metrics = GridColumnMetrics.resolve(viewportWidth: viewportWidth,
                minimumInset: viewportWidth * CGFloat(minimumInsetRatio), columns: columns ?? store.layout.columns,
                preferredIconSize: store.iconSize, rowHeight: rowHeight)
            let rowCount = max(1, (ids.count + metrics.columns - 1) / metrics.columns)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: metrics.spacing), count: metrics.columns), spacing: 0) {
                        ForEach(ids, id: \.self) { id in
                            tile(id, height: rowHeight, size: metrics.tileSize, focused: focused == id,
                                 frameSpace: frameSpace, motionVisible: motionVisible, measureCellFrame: true)
                                .equatable()
                                .id(id).transition(.identity)
                        }
                    }
                    .frame(width: metrics.gridWidth, height: CGFloat(rowCount) * CGFloat(rowHeight), alignment: .topLeading)
                    .frame(width: viewportWidth, alignment: .top)
                }
                .onChange(of: store.keyboardFocus) { _, id in if let id { reader.scrollTo(id) } }
            }
        }
        .background(gridBoundsReader)
    }

    func pageGrid(metrics: GridColumnMetrics, height: Double, ids: [String], focused: String?, frameSpace: AnyHashable, motionVisible: Bool) -> some View {
        PageGridLayout(columns: metrics.columns, width: metrics.gridWidth, rowHeight: height) {
            ForEach(ids, id: \.self) { id in
                tile(id, height: height, size: metrics.tileSize, focused: focused == id,
                     frameSpace: frameSpace, motionVisible: motionVisible, measureCellFrame: false)
                    .equatable()
                    .id(id).transition(.identity)
            }
        }
    }

    func tile(_ id: String, height: Double, size: CGFloat, focused: Bool, frameSpace: AnyHashable, motionVisible: Bool, measureCellFrame: Bool) -> LauncherTile {
        let app = store.apps[id]
        let artwork = app?.icon ?? (dropFlight?.folder == id ? dropFlight!.preview : store.folderIcon(id))
        let renderState = TileRenderState(id: id, app: app, artwork: ObjectIdentifier(artwork), name: store.name(id),
            size: size, frameSpace: frameSpace, focused: focused, selected: store.selection.contains(id),
            hidden: store.dragging.contains(id) || dropFlight?.moving.contains(id) == true || reorderFlight?.moving.contains(id) == true,
            dropTarget: isFolderDropTarget(id), hideNames: store.layout.hideNames, uninstall: store.uninstallMode && store.canUninstall(id),
            motionVisible: motionVisible && store.presented, renamingApp: store.renamingApp == id,
            // 文件夹展开时，保留的根图层仍挂载在后方；此时只允许可见的文件夹标题创建编辑器，
            // 否则隐藏的第二个输入框会抢占焦点并立刻提交。
            renamingFolder: store.renamingFolder == id && store.openFolder == nil, showingInformation: store.showingInformation,
            hasAlias: store.layout.aliases[id] != nil, folders: FolderMenuState(folders: store.layout.folders),
            runningApplication: runningApplications.application(at: id), reduceMotion: reduceMotion)
        let gate = interactionGate
        let store = self.store
        return LauncherTile(store: store, renderState: renderState, artwork: artwork, height: height,
            reorderOffset: reorderOffsets[id] ?? .zero, dropEdge: dropEdge(for: id), measureCellFrame: measureCellFrame,
            isReady: { gate.permits(GridInteractionIdentity(store: store), presented: store.presented) }) {
                searchFocus.request(false)
                DispatchQueue.main.async { store.rename(id) }
            }
    }
}

extension Notification.Name {
    static let launcherShown = Notification.Name("launcherShown")
}
