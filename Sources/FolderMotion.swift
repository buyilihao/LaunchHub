// 文件夹展开/收起转场、面板缩放变换与图标入夹飞行动画：在双层 NativeLayerMotion 上协调根网格与文件夹切换。

import SwiftUI

/// 每次转场独立持有自身内容、页码与焦点快照；退场中的文件夹不会在 Store.openFolder 变更时提前渲染根网格。
struct GridPresentation: Equatable {
    let identity: GridInteractionIdentity
    let pages: [[String]]
    let items: [String]
    let page: Int
    let focused: String?
    let title: String
    @MainActor init(store: Store, pages: [[String]]? = nil, page: Int? = nil) {
        identity = GridInteractionIdentity(store: store)
        self.pages = pages ?? store.displayedPages
        items = pages?.flatMap { $0 } ?? store.visible
        self.page = max(0, min(page ?? store.page, max(0, self.pages.count - 1)))
        focused = store.focusedItem
        title = store.openFolder.map { store.name($0) } ?? ""
    }
    var currentItems: [String] {
        identity.scrolling ? items : (pages.isEmpty ? [] : pages[page])
    }
    var pageCount: Int { max(1, pages.count) }
    var folder: String? { identity.query.isEmpty ? identity.folder : nil }
}

/// 打开文件夹时保持根网格层挂载，并在展开与收起（含中途打断）两个方向上保留源文件夹图标矩形。
struct FolderMotion<Content: View>: View {
    let target: GridPresentation
    let sourceFrame: (String) -> TileHitArea?
    let animate: Bool
    let presented: Bool
    let reduceMotion: Bool
    let managePresentation: Bool
    let rasterizeDuringMotion: Bool
    let gate: GridInteractionGate
    let hitGeometry: LauncherHitGeometry?
    let collapsedTransform: (GridPresentation, CGRect?, CGSize) -> CGAffineTransform
    @State private var root: GridPresentation?
    @State private var folder: GridPresentation?
    @State private var expanded: Bool
    @State private var origin: CGRect?
    @State private var transitionRevision: UInt64?
    @State private var presentationRevision: UInt64?
    @State private var presentationMotionRevision: UInt64?
    @State private var presentationTiming: LayerMotionTiming?
    @State private var presentationExpanded: Bool
    @State private var motionRevision: UInt64 = 0
    @State private var completion: (() -> Void)?
    @State private var sync = LayerMotionSync()
    @ViewBuilder let content: (GridPresentation, CGRect?, Bool) -> Content
    init(target: GridPresentation, sourceFrame: @escaping (String) -> TileHitArea?, animate: Bool,
         presented: Bool = true, reduceMotion: Bool = false, managePresentation: Bool = false,
         rasterizeDuringMotion: Bool = true, gate: GridInteractionGate, hitGeometry: LauncherHitGeometry? = nil,
         collapsedTransform: @escaping (GridPresentation, CGRect?, CGSize) -> CGAffineTransform,
         @ViewBuilder content: @escaping (GridPresentation, CGRect?, Bool) -> Content) {
        self.target = target; self.sourceFrame = sourceFrame; self.animate = animate
        self.presented = presented; self.reduceMotion = reduceMotion; self.managePresentation = managePresentation
        self.rasterizeDuringMotion = rasterizeDuringMotion; self.gate = gate
        self.hitGeometry = hitGeometry; self.collapsedTransform = collapsedTransform; self.content = content
        _root = State(initialValue: target.folder == nil ? target : nil)
        _folder = State(initialValue: target.folder == nil ? nil : target)
        _expanded = State(initialValue: target.folder != nil)
        _presentationExpanded = State(initialValue: managePresentation ? false : true)
    }
    init(target: GridPresentation, sourceFrames: [String: TileHitArea], animate: Bool,
         presented: Bool = true, reduceMotion: Bool = false, managePresentation: Bool = false,
         rasterizeDuringMotion: Bool = true, gate: GridInteractionGate,
         hitGeometry: LauncherHitGeometry? = nil,
         collapsedTransform: @escaping (GridPresentation, CGRect?, CGSize) -> CGAffineTransform,
         @ViewBuilder content: @escaping (GridPresentation, CGRect?, Bool) -> Content) {
        self.init(target: target, sourceFrame: { sourceFrames[$0] }, animate: animate,
                  presented: presented, reduceMotion: reduceMotion, managePresentation: managePresentation,
                  rasterizeDuringMotion: rasterizeDuringMotion, gate: gate,
                  hitGeometry: hitGeometry, collapsedTransform: collapsedTransform, content: content)
    }
    /// 计算绕视图中心缩放的仿射变换（用于 anchorPoint 为左上角的图层）。
    private func centeredScale(_ scale: CGFloat, in size: CGSize) -> CGAffineTransform {
        guard scale != 1 else { return .identity }
        return CGAffineTransform(translationX: size.width * (1 - scale) / 2,
                                 y: size.height * (1 - scale) / 2).scaledBy(x: scale, y: scale)
    }
    var body: some View {
        GeometryReader { geometry in
            let folderTiming: LayerMotionTiming? = animate && transitionRevision != nil ? (expanded ? .folderOpen : .folderClose) : nil
            let activeTiming: LayerMotionTiming? = folderTiming ?? (reduceMotion ? nil : presentationTiming)
            let presentationScale: CGFloat = managePresentation && !reduceMotion && !presentationExpanded ? 1.045 : 1
            let openingFromCollapsed = managePresentation && !reduceMotion && presentationMotionRevision != nil && presentationExpanded
            ZStack {
                if let root {
                    let scale: CGFloat = (animate && expanded) ? 1.08 : presentationScale
                    let transform = centeredScale(scale, in: geometry.size)
                    let rootInitial: LayerMotionState? = (openingFromCollapsed && !expanded)
                        ? LayerMotionState(transform: centeredScale(1.045, in: geometry.size), opacity: 1) : nil
                    NativeLayerMotion(state: LayerMotionState(transform: transform, opacity: expanded ? 0 : 1),
                                      initial: rootInitial,
                                      revision: motionRevision, timing: activeTiming,
                                      geometryTarget: hitGeometry.map { LayerGeometryTarget(store: $0, isFolder: false, isPage: false) },
                                      freezeContent: expanded && transitionRevision == nil,
                                      rasterizeDuringMotion: rasterizeDuringMotion,
                                      sync: sync,
                                      completed: { finish($0, isFolder: false) }) {
                        content(root, nil, !expanded || transitionRevision != nil)
                    }.zIndex(0)
                }
                if let folder {
                    let collapsed = LayerMotionState(transform: animate ? collapsedTransform(folder, origin, geometry.size) : .identity, opacity: 0)
                    let expandedState = LayerMotionState(transform: centeredScale(presentationScale, in: geometry.size), opacity: 1)
                    let folderInitial: LayerMotionState? = transitionRevision != nil
                        ? collapsed
                        : ((openingFromCollapsed && expanded)
                            ? LayerMotionState(transform: centeredScale(1.045, in: geometry.size), opacity: 1) : nil)
                    NativeLayerMotion(state: expanded ? expandedState : collapsed,
                                      initial: folderInitial,
                                      revision: motionRevision, timing: activeTiming,
                                      geometryTarget: hitGeometry.map { LayerGeometryTarget(store: $0, isFolder: true, isPage: false) },
                                      freezeContent: !expanded && transitionRevision != nil,
                                      rasterizeDuringMotion: rasterizeDuringMotion,
                                      sync: sync,
                                      completed: { finish($0, isFolder: true) }) {
                        content(folder, origin, true)
                    }.zIndex(1)
                }
            }
        }
        .onChange(of: presented, initial: true) { _, visible in
            guard managePresentation else { return }
            let revision = gate.beginPresentation(visible)
            presentationRevision = revision
            motionRevision &+= 1
            presentationMotionRevision = motionRevision
            presentationTiming = reduceMotion ? nil : (visible ? .presentationShow : .presentationHide)
            presentationExpanded = visible
        }
        .onChange(of: target) { previous, next in
            guard previous.folder != next.folder else {
                if next.folder == nil { root = next } else { folder = next }
                return
            }
            if next.folder == nil { root = next }
            else {
                origin = next.folder.flatMap { sourceFrame($0)?.regions.first }
                folder = next
            }
            let revision = gate.beginContainer()
            transitionRevision = revision
            motionRevision &+= 1
            if presentationRevision != nil { presentationMotionRevision = motionRevision }
            // 同时存在根层与新文件夹展开时，使用 LayerMotionSync 让两层在布局完成后同帧启动动画。
            if animate && next.folder != nil && root != nil {
                sync.arm(revision: motionRevision, participants: 2)
            } else {
                sync.discard()
            }
            // 关闭文件夹返回根网格时同步重新锁住目标页门控，待转场结束后一并放行。
            let returningPage = next.folder == nil ? gate.beginPage(next.identity) : nil
            completion = {
                if let returningPage { gate.completePage(returningPage, identity: next.identity) }
                gate.completeContainer(revision)
            }
            expanded = next.folder != nil
        }
    }
    /// 按 revision 与主导图层（根层或文件夹层）匹配完成回调，回收退场文件夹并更新交互门控。
    private func finish(_ revision: UInt64, isFolder: Bool) {
        if isFolder && revision == motionRevision && transitionRevision != nil {
            transitionRevision = nil
            if !expanded { folder = nil }
            completion?(); completion = nil
        }
        if managePresentation, revision == presentationMotionRevision, let pRev = presentationRevision,
           (expanded ? isFolder : !isFolder) {
            presentationRevision = nil
            presentationMotionRevision = nil
            presentationTiming = nil
            gate.completePresentation(pRev, visible: presentationExpanded)
        }
    }
}

/// 使用等比变换保持应用图标不失真，同时将面板平移缩放至实际文件夹图标位置；该变换独立于命中测试。
enum FolderPanelTransform {
    static func transform(progress: CGFloat, source: CGRect, destination: CGRect, size: CGSize) -> CGAffineTransform {
        let collapsed = min(1, source.width / destination.width)
        let scale = collapsed + (1 - collapsed) * progress
        let dx = (source.midX - destination.midX) * (1 - progress)
        let dy = (source.midY - destination.midY) * (1 - progress)
        return CGAffineTransform(translationX: dx + destination.midX * (1 - scale),
                                 y: dy + destination.midY * (1 - scale)).scaledBy(x: scale, y: scale)
    }
}
/// 已保存布局在松手瞬间即已生效；此结构仅保留过渡期的可见占位与飞行精灵直至图标落入文件夹，不执行二次持久化。
struct FolderDropFlight: Identifiable {
    struct Sprite: Identifiable {
        let id: String
        let image: NSImage
        let start: CGRect
        let memberIndex: Int
    }
    let id = UUID()
    let sprites: [Sprite]
    let folder: String
    let moving: Set<String>
    let destination: CGRect
    let preview: NSImage
    let pages: [[String]]
    let page: Int
    let revision: UInt64
}
/// 文件夹投放悬停放大、入夹落位及收尾动画的外观常量与几何辅助。
enum FolderDropAppearance {
    static let hoverScale: CGFloat = 1.24
    static let hoverAnimation = Animation.spring(response: 0.26, dampingFraction: 0.82)
    static let landingAnimation = Animation.timingCurve(0.22, 0.72, 0.18, 1, duration: 0.28)
    static let settleAnimation = Animation.spring(response: 0.28, dampingFraction: 0.9)
    /// 悬停放大增幅的一半，并额外预留弹簧过冲与图标阴影空间。
    static func verticalOverflow(iconSize: CGFloat) -> CGFloat {
        ceil(iconSize * (hoverScale - 1) / 2) + 12
    }
    static func expanded(_ rect: CGRect) -> CGRect {
        rect.insetBy(dx: -rect.width * (hoverScale - 1) / 2, dy: -rect.height * (hoverScale - 1) / 2)
    }
}

/// 分页裁剪必须隐藏左右邻页，但首末行投放目标放大时允许越出视口上下边界；此 Shape 仅改变绘制裁剪区。
struct PageViewportClip: Shape {
    let verticalOverflow: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: -verticalOverflow))
    }
}
/// 图标入夹飞行覆盖层：将拖拽精灵缩放到目标文件夹对应缩略图槽位后触发完成回调。
struct FolderDropFlightView: View {
    let flight: FolderDropFlight
    let completed: () -> Void
    @State private var arrived = false
    var body: some View {
        ZStack {
            ForEach(flight.sprites) { sprite in
                let end = AppArtwork.thumbnailFrame(index: sprite.memberIndex, in: flight.destination)
                Image(nsImage: sprite.image).resizable().interpolation(.high)
                    .frame(width: sprite.start.width, height: sprite.start.height)
                    .scaleEffect(arrived ? end.width / sprite.start.width : 1)
                    .position(arrived ? CGPoint(x: end.midX, y: end.midY) : CGPoint(x: sprite.start.midX, y: sprite.start.midY))
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(FolderDropAppearance.landingAnimation, completionCriteria: .removed) {
                arrived = true
            } completion: { completed() }
        }
    }
}
