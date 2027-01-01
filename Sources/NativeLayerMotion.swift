// SwiftUI 到 AppKit 原生图层动画的桥接层：定义动画状态、时序曲线、双视图同帧同步器与跨宿主几何采集。

import AppKit
import QuartzCore
import SwiftUI

/// 类型擦除的内容令牌：仅在调用方提供的渲染依赖确实变化时才替换 NSHostingView 的根视图。
struct LayerContentToken: Equatable {
    private let equals: (LayerContentToken) -> Bool
    private let storage: Any
    init<T: Equatable>(_ value: T) {
        storage = value
        equals = { other in (other.storage as? T).map { $0 == value } ?? false }
    }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.equals(rhs) }
}

/// 图层目标视觉状态（左上角基准仿射变换与不透明度）。
struct LayerMotionState: Equatable {
    var transform: CGAffineTransform = .identity
    var opacity: Float = 1
}

/// 各类导航转场的时长与三次贝塞尔控制点配置。
struct LayerMotionTiming: Equatable {
    let duration: TimeInterval
    let x1: Float, y1: Float, x2: Float, y2: Float
    // 将可见位移均匀分散到整段转场中，避免在前 100 ms 内走完约 80% 行程；
    // 平缓起步可减小早期相邻帧跨度，刷新节拍仍由 Core Animation 适配目标显示器。
    static let page = Self(duration: 0.42, x1: 0.25, y1: 0.1, x2: 0.25, y2: 1)
    static let folderOpen = Self(duration: 0.36, x1: 0.25, y1: 0.18, x2: 0.4, y2: 1)
    // 关闭收起需干脆迅速，减少慢速拖尾停留时间。
    static let folderClose = Self(duration: 0.24, x1: 0.25, y1: 0.1, x2: 0.55, y2: 1)
    // 与 NSWindow.alphaValue 淡入淡出曲线保持一致（CAMediaTimingFunction 的 easeOut / easeIn）。
    static let presentationShow = Self(duration: 0.24, x1: 0, y1: 0, x2: 0.58, y2: 1)
    static let presentationHide = Self(duration: 0.16, x1: 0.42, y1: 0, x2: 1, y2: 1)
}

/// 指定当前动画宿主采集到的几何写入 LauncherHitGeometry 的目标槽位。
struct LayerGeometryTarget {
    let store: LauncherHitGeometry
    let isFolder: Bool
    let isPage: Bool
}

/// 同步成对的 LayerMotionView（例如根网格放大退场与新挂载文件夹缩放进场），
/// 确保双方在布局完成后于同一帧提交 Core Animation 动画组。
@MainActor final class LayerMotionSync {
    private var revision: UInt64?
    private var expected = 0
    private var actions: [() -> Void] = []

    func arm(revision: UInt64, participants: Int) {
        discard()
        guard participants > 1 else { return }
        self.revision = revision
        self.expected = participants
    }

    func enqueue(revision: UInt64, action: @escaping () -> Void) {
        guard self.revision == revision, expected > 1 else {
            action()
            return
        }
        actions.append(action)
        if actions.count >= expected {
            flush()
        }
    }

    func flush(revision: UInt64? = nil) {
        if let revision, self.revision != revision { return }
        let pending = actions
        discard()
        guard !pending.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for action in pending { action() }
        CATransaction.commit()
    }

    func discard() {
        actions = []
        expected = 0
        revision = nil
    }
}

/// 将 SwiftUI 子树包装到独立 AppKit 动画图层容器中，支持内容冻结、光栅化缓存与跨边界几何收集。
struct NativeLayerMotion<Content: View>: View {
    let state: LayerMotionState
    var initial: LayerMotionState? = nil
    // 分页长条在滑入视口前必须已按超出视口的完整内容尺寸完成布局绘制。
    var contentSize: CGSize? = nil
    let revision: UInt64
    let timing: LayerMotionTiming?
    var geometryTarget: LayerGeometryTarget? = nil
    var computedCells: [String: CGRect]? = nil
    var freezeContent: Bool = false
    var contentToken: LayerContentToken? = nil
    var rasterizeDuringMotion: Bool = false
    var sync: LayerMotionSync? = nil
    let completed: (UInt64) -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            LayerMotionBridge(size: contentSize ?? proxy.size, state: state, initial: initial,
                              revision: revision, timing: timing, geometryTarget: geometryTarget,
                              computedCells: computedCells, freezeContent: freezeContent,
                              contentToken: contentToken,
                              rasterizeDuringMotion: rasterizeDuringMotion, sync: sync,
                              completed: completed, content: content)
        }
    }
}

private struct LayerMotionBridge<Content: View>: NSViewRepresentable {
    let size: CGSize
    let state: LayerMotionState
    let initial: LayerMotionState?
    let revision: UInt64
    let timing: LayerMotionTiming?
    let geometryTarget: LayerGeometryTarget?
    let computedCells: [String: CGRect]?
    let freezeContent: Bool
    let contentToken: LayerContentToken?
    let rasterizeDuringMotion: Bool
    let sync: LayerMotionSync?
    let completed: (UInt64) -> Void
    let content: () -> Content

    /// 维护偏好几何增量更新、宿主所有权清理以及动画期内容冻结状态。
    final class Coordinator {
        var geometry = LayerMotionGeometry()
        var target: LayerGeometryTarget?
        var contentFrozen = false
        var hasContent = false
        var lastSize = CGSize.zero
        var lastToken: LayerContentToken?

        @MainActor func update<Value: Equatable>(_ key: WritableKeyPath<LayerMotionGeometry, Value>, _ value: Value) {
            guard geometry[keyPath: key] != value else { return }
            geometry[keyPath: key] = value
            publish()
        }
        @MainActor func publish() {
            guard let target else { return }
            let owner = ObjectIdentifier(self)
            if target.isPage {
                target.store.updatePage(isFolder: target.isFolder, owner: owner, geometry: geometry)
            } else {
                target.store.updateContainer(isFolder: target.isFolder, owner: owner, geometry: geometry)
            }
        }
        @MainActor func publishComputedCells(_ cells: [String: CGRect]?) {
            guard let target, target.isPage, let cells else { return }
            target.store.updateComputedCells(isFolder: target.isFolder, owner: ObjectIdentifier(self), cells: cells)
        }
        @MainActor func clear() {
            guard let target else { return }
            let owner = ObjectIdentifier(self)
            if target.isPage {
                target.store.clearPage(isFolder: target.isFolder, owner: owner)
                target.store.clearComputedCells(isFolder: target.isFolder, owner: owner)
            } else {
                target.store.clearContainer(isFolder: target.isFolder, owner: owner)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> LayerMotionView { LayerMotionView() }
    func updateNSView(_ view: LayerMotionView, context: Context) {
        let collector = context.coordinator
        collector.target = geometryTarget
        collector.publishComputedCells(computedCells)
        let sizeChanged = collector.lastSize != size
        let tokenChanged = contentToken == nil || collector.lastToken != contentToken
        let shouldUpdateContent: Bool
        if freezeContent {
            // 冻结态仅在首次布局、尺寸变化，或刚进入冻结且内容依赖发生变化时刷新一次；
            // 已冻结的隐藏子树不再响应选择/翻页等瞬时变化，避免整树 AttributeGraph 重算。
            shouldUpdateContent = !collector.hasContent || sizeChanged || (!collector.contentFrozen && tokenChanged)
            collector.contentFrozen = true
        } else {
            collector.contentFrozen = false
            shouldUpdateContent = contentToken == nil || !collector.hasContent || sizeChanged || tokenChanged
        }
        if shouldUpdateContent {
            collector.hasContent = true
            collector.lastSize = size
            collector.lastToken = contentToken
            // 仅显式传递公开样式环境值；整体复制 Environment 会把外层宿主与辅助功能上下文带入独立子树。
            let styled = content()
                .environment(\.colorScheme, context.environment.colorScheme)
                .environment(\.locale, context.environment.locale)
                .environment(\.layoutDirection, context.environment.layoutDirection)
                .environment(\.isEnabled, context.environment.isEnabled)
                .environment(\.font, context.environment.font)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
            if let target = geometryTarget {
                if target.isPage {
                    view.host.rootView = AnyView(styled
                        .onPreferenceChange(TileFrames.self) { collector.update(\.tiles, $0) }
                        .onPreferenceChange(UninstallButtonFrames.self) { collector.update(\.uninstall, $0) })
                } else {
                    view.host.rootView = AnyView(styled
                        .onPreferenceChange(TileFrames.self) { collector.update(\.tiles, $0) }
                        .onPreferenceChange(CellFrames.self) { collector.update(\.cells, $0) }
                        .onPreferenceChange(PageFrames.self) { collector.update(\.pages, $0) }
                        .onPreferenceChange(UninstallButtonFrames.self) { collector.update(\.uninstall, $0) }
                        .onPreferenceChange(GridViewportBounds.self) { collector.update(\.grid, $0) }
                        .onPreferenceChange(FolderPanelBounds.self) { collector.update(\.folder, $0) }
                        .onPreferenceChange(LauncherControlFrames.self) { collector.update(\.controls, $0) })
                }
            } else {
                view.host.rootView = AnyView(styled)
            }
        }
        view.update(size: size, state: state, initial: initial, revision: revision, timing: timing,
                    rasterizeDuringMotion: rasterizeDuringMotion,
                    layoutNeeded: shouldUpdateContent || sizeChanged, sync: sync, completed: completed)
    }

    static func dismantleNSView(_ view: LayerMotionView, coordinator: Coordinator) {
        coordinator.clear()
        view.dismantle()
    }
}
