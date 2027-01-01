// 分页网格与原生图层翻页动效：负责水平分页滑动、邻页预挂载及活跃页命中测试门控。
// 仅当前活跃页将页内局部几何转换为稳态窗口坐标上报，防止翻页动画位移污染命中区域。

import SwiftUI

private struct PageCoordinateSpace: Hashable { let folder: String?; let index: Int }
private struct PageMotionTarget: Equatable {
    let identity: GridInteractionIdentity
    let index: Int
    let active: Bool
}
/// 分页条内容缓存令牌：外层渲染令牌与分页挂载区间未变时不重建宿主的 SwiftUI 子树。
private struct PageMotionContentToken: Equatable {
    let outer: LayerContentToken
    let pages: ClosedRange<Int>
    let metrics: GridColumnMetrics
    let cellHeight: CGFloat
    let viewportWidth: CGFloat
    let contentSize: CGSize
}
/// 将页面命中测试与 GridInteractionGate 绑定，防止转场未落稳时误触图块。
private struct PageHitTestingGate: ViewModifier {
    @ObservedObject var gate: GridInteractionGate
    let active: Bool
    let identity: GridInteractionIdentity
    let presented: Bool
    func body(content: Content) -> some View {
        content.allowsHitTesting(active && gate.permits(identity, presented: presented))
    }
}
/// 基于 NativeLayerMotion 驱动分页水平位移动画，并在落稳前后管理邻页预热与门控修订号。
private struct PageMotion<Content: View>: View {
    let target: PageMotionTarget
    let pageCount: Int
    let width: CGFloat
    let contentSize: CGSize
    let metrics: GridColumnMetrics
    let cellHeight: CGFloat
    let animate: Bool
    let rasterizeDuringMotion: Bool
    let gate: GridInteractionGate
    let geometryTarget: LayerGeometryTarget?
    let computedCells: [String: CGRect]?
    let contentToken: LayerContentToken?
    let isCurrent: (GridInteractionIdentity) -> Bool
    @State private var renderedIndex: Int
    @State private var mounted: PageMountState
    @State private var timing: LayerMotionTiming?
    @State private var completion: (() -> Void)?
    @ViewBuilder let content: (ClosedRange<Int>) -> Content

    init(target: PageMotionTarget, pageCount: Int, width: CGFloat, contentSize: CGSize,
         metrics: GridColumnMetrics, cellHeight: CGFloat, animate: Bool,
         rasterizeDuringMotion: Bool, gate: GridInteractionGate,
         geometryTarget: LayerGeometryTarget?, computedCells: [String: CGRect]?,
         contentToken: LayerContentToken? = nil,
         isCurrent: @escaping (GridInteractionIdentity) -> Bool,
         @ViewBuilder content: @escaping (ClosedRange<Int>) -> Content) {
        self.target = target; self.pageCount = pageCount; self.width = width; self.contentSize = contentSize
        self.metrics = metrics; self.cellHeight = cellHeight
        self.animate = animate; self.rasterizeDuringMotion = rasterizeDuringMotion; self.gate = gate
        self.geometryTarget = geometryTarget
        self.computedCells = computedCells; self.contentToken = contentToken; self.content = content
        self.isCurrent = isCurrent
        _renderedIndex = State(initialValue: target.index)
        _mounted = State(initialValue: PageMountState(index: target.index))
    }
    private var shouldWarmNeighbors: Bool { animate && target.identity.query.isEmpty && pageCount > 1 }
    private var resolvedContentToken: LayerContentToken? {
        contentToken.map {
            LayerContentToken(PageMotionContentToken(outer: $0, pages: mounted.pages, metrics: metrics,
                cellHeight: cellHeight, viewportWidth: width, contentSize: contentSize))
        }
    }
    var body: some View {
        NativeLayerMotion(state: LayerMotionState(transform: CGAffineTransform(translationX: -CGFloat(renderedIndex) * width, y: 0)),
                          contentSize: contentSize,
                          revision: mounted.revision, timing: animate ? timing : nil,
                          geometryTarget: geometryTarget, computedCells: computedCells,
                          contentToken: resolvedContentToken,
                          rasterizeDuringMotion: rasterizeDuringMotion, completed: { revision in
            guard revision == mounted.revision else { return }
            completion?(); completion = nil
        }) { content(mounted.pages) }
        .onChange(of: target, initial: true) { previous, current in
            // 保留中或正在卸载的 hosting 树仍可能派发更新；只有当前活跃的浏览上下文才能接管页面输入。
            guard current.active, isCurrent(current.identity) else { return }
            let revision = gate.beginPage(current.identity)
            let animated = animate && previous.active && previous.identity.sharesContainer(with: current.identity) && previous.index != current.index
            timing = animated ? .page : nil
            let mountRevision = mounted.begin(index: current.index, animated: animated)
            let warm = animate && current.identity.query.isEmpty && pageCount > 1
            let count = pageCount
            completion = {
                mounted.complete(mountRevision, index: current.index, pageCount: count, warmNeighbors: warm)
                gate.completePage(revision, identity: current.identity)
            }
            renderedIndex = current.index
        }
        .onChange(of: pageCount) { _, count in
            guard completion == nil, target.active else { return }
            mounted.warm(around: renderedIndex, pageCount: count, enabled: animate && target.identity.query.isEmpty && count > 1)
        }
        .onChange(of: animate) { _, enabled in
            guard completion == nil, target.active else { return }
            mounted.warm(around: renderedIndex, pageCount: pageCount, enabled: enabled && target.identity.query.isEmpty && pageCount > 1)
        }
    }
}
/// 分页模式网格容器：预计算当前页单元框、驱动水平翻页，并保留纵向溢出裁切以容纳文件夹落位放大动效。
struct LauncherPageGrid<Page: View>: View {
    let snapshot: GridPresentation
    let horizontalInset: Double
    let rowHeight: Double?
    let iconSize: Double
    let columns: Int
    let rows: Int
    let presented: Bool
    let reduceMotion: Bool
    let motionVisible: Bool
    let rasterizeDuringMotion: Bool
    let interactionIdentity: GridInteractionIdentity
    let interactionGate: GridInteractionGate
    let hitGeometry: LauncherHitGeometry?
    let contentToken: LayerContentToken?
    let isCurrent: (GridInteractionIdentity) -> Bool
    @ViewBuilder let pageContent: (GridColumnMetrics, Double, [String], String?, AnyHashable, Bool) -> Page

    var body: some View {
        let contents = snapshot.pages
        let selected = snapshot.page
        let isActive = snapshot.identity == interactionIdentity
        GeometryReader { viewport in
            let origin = viewport.frame(in: .named("launcher")).origin
            let cellHeight = rowHeight ?? max(1, viewport.size.height / Double(rows))
            let metrics = GridColumnMetrics.resolve(viewportWidth: viewport.size.width,
                minimumInset: CGFloat(horizontalInset), columns: columns,
                preferredIconSize: iconSize, rowHeight: Double(cellHeight))
            let computedCells: [String: CGRect]? = {
                guard isActive else { return nil }
                guard contents.indices.contains(selected) else { return [:] }
                let gridLayout = PageGridLayout(columns: metrics.columns, width: metrics.gridWidth, rowHeight: cellHeight)
                var result: [String: CGRect] = [:]
                result.reserveCapacity(contents[selected].count)
                for (offset, id) in contents[selected].enumerated() {
                    result[id] = gridLayout.frame(at: offset).offsetBy(dx: metrics.sideInset + origin.x, dy: origin.y)
                }
                return result
            }()
            PageMotion(target: PageMotionTarget(identity: snapshot.identity, index: selected, active: isActive),
                       pageCount: contents.count, width: viewport.size.width,
                       contentSize: CGSize(width: viewport.size.width * CGFloat(contents.count), height: viewport.size.height),
                       metrics: metrics, cellHeight: cellHeight,
                       animate: !reduceMotion && presented, rasterizeDuringMotion: rasterizeDuringMotion, gate: interactionGate,
                       geometryTarget: hitGeometry.map { LayerGeometryTarget(store: $0, isFolder: snapshot.folder != nil, isPage: true) },
                       computedCells: computedCells, contentToken: contentToken, isCurrent: isCurrent) { mountedPages in
            HStack(alignment: .top, spacing: 0) {
                ForEach(contents.indices, id: \.self) { index in
                    Group {
                        if mountedPages.contains(index) {
                            pageContent(metrics, cellHeight,
                                     contents[index], snapshot.focused,
                                     PageCoordinateSpace(folder: snapshot.folder, index: index), motionVisible && index == selected)
                                .padding(.horizontal, metrics.sideInset)
                        } else { Color.clear }
                    }
                        .frame(width: viewport.size.width, height: viewport.size.height, alignment: .top)
                        .coordinateSpace(name: PageCoordinateSpace(folder: snapshot.folder, index: index))
                        .modifier(PageHitTestingGate(gate: interactionGate, active: index == selected && isActive,
                                                     identity: snapshot.identity, presented: presented))
                        .accessibilityHidden(index != selected || !isActive)
                        // 外层偏移做动画时页内局部几何保持恒定；交互系统只采用选中页的稳态窗口坐标。
                        .transformPreference(TileFrames.self) { frames in
                            frames = index == selected ? frames.mapValues { $0.offsetBy(dx: origin.x, dy: origin.y) } : [:]
                        }
                        .transformPreference(UninstallButtonFrames.self) { frames in
                            frames = index == selected ? frames.mapValues { $0.offsetBy(dx: origin.x, dy: origin.y) } : [:]
                        }
                }
            }
            }.preference(key: GridViewportBounds.self, value: viewport.frame(in: .named("launcher")))
        }
        .clipShape(PageViewportClip(verticalOverflow: FolderDropAppearance.verticalOverflow(iconSize: iconSize)))
        .id(snapshot.identity.query)
    }
}
