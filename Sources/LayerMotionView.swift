// AppKit 原生图层动画承载视图：持有独立 moving 容器层与 NSHostingView，通过 CAAnimationGroup 驱动平滑转场。

import AppKit
import QuartzCore
import SwiftUI

/// 独立持有 AppKit 容器层，绝不直接操作 SwiftUI 私有后备图层。
/// 先一次性将原生几何设至终态，再动画化 presentation layer，使落定后的悬停、右键菜单与辅助功能边界同步到位。
final class LayerMotionView: NSView {
    private final class MovingView: NSView { override var isFlipped: Bool { true } }
    /// 隐藏图层及其内部嵌套宿主的 SwiftUI 子树在直接查询辅助功能子节点时也会被跳过，避免已冻结的隐藏网格继续暴露图标。
    final class MotionHostingView: NSHostingView<AnyView> {
        private var hasHiddenMotionAncestor: Bool {
            var view = superview
            while let current = view {
                if let motion = current as? LayerMotionView, motion.hiddenForAccessibility { return true }
                view = current.superview
            }
            return false
        }
        override func accessibilityChildren() -> [Any]? {
            guard !hasHiddenMotionAncestor else { return nil }
            return super.accessibilityChildren()
        }
    }
    let moving: NSView = MovingView()
    let host = MotionHostingView(rootView: AnyView(EmptyView()))
    private var hiddenForAccessibility: Bool { target?.opacity == 0 }
    private var revision: UInt64?
    private var target: LayerMotionState?
    private var timing: LayerMotionTiming?
    private var contentSize = CGSize.zero
    private var generation: UInt64 = 0
    private var delegate: MotionCompletion?
    private var pending: (() -> Void)?
    private weak var pendingSync: LayerMotionSync?
    private var pendingSyncRevision: UInt64?
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = false
        moving.wantsLayer = true
        moving.clipsToBounds = false
        host.sizingOptions = []
        host.clipsToBounds = false
        addSubview(moving)
        moving.addSubview(host)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            let update = pending; pending = nil
            update?()
        } else { cancel() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // 隐藏但保持挂载的根网格层不得拦截文件夹背景点击。
        guard target?.opacity != 0 else { return nil }
        return super.hitTest(point)
    }

    func cancel() {
        generation &+= 1
        delegate = nil
        moving.layer?.removeAnimation(forKey: "navigation")
        moving.layer?.shouldRasterize = false
    }

    /// 视图拆卸时取消挂起更新，并冲刷未执行的同帧同步器以避免配对视图永久等待。
    func dismantle() {
        pending = nil
        if let sync = pendingSync, let syncRev = pendingSyncRevision {
            pendingSync = nil
            pendingSyncRevision = nil
            sync.flush(revision: syncRev)
        }
        cancel()
    }

    func update(size: CGSize, state: LayerMotionState, initial: LayerMotionState?, revision: UInt64,
                timing: LayerMotionTiming?, rasterizeDuringMotion: Bool = false,
                layoutNeeded: Bool = true, sync: LayerMotionSync? = nil,
                completed: @escaping (UInt64) -> Void) {
        guard window != nil else {
            // 插入阶段的更新先于 AppKit 挂载到窗口到达；延迟至附着窗口后再执行，以获取真实屏幕参数。
            pendingSync = sync
            pendingSyncRevision = revision
            pending = { [weak self] in
                self?.update(size: size, state: state, initial: initial, revision: revision, timing: timing,
                             rasterizeDuringMotion: rasterizeDuringMotion, layoutNeeded: layoutNeeded,
                             sync: sync, completed: completed)
            }
            return
        }
        pendingSync = nil
        pendingSyncRevision = nil
        guard self.revision != revision || target != state || contentSize != size || self.timing != timing else { return }
        let first = self.revision == nil
        let resized = !first && contentSize != size
        let layer = moving.layer!
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.frame = CGRect(origin: .zero, size: size)
        let previous = layer.presentation() ?? layer
        // 复用且已隐藏落定的图层（例如收起后保留的文件夹层）必须重置到本次转场的初始收起位，
        // 否则再次展开会从上一个文件夹的图标位置开始动画。
        let resetHidden = !first && initial != nil && target?.opacity == 0 && previous.opacity == 0
        if first { apply(initial ?? state, size: size) }
        else if resetHidden, let initial { apply(initial, size: size) }
        // 在取消旧动画前从 presentation layer 采样当前可见视觉状态，使被打断的转场无缝衔接。
        let visible = resetHidden ? layer : (layer.presentation() ?? layer)
        let oldPosition = visible.position
        let oldTransform = visible.transform
        let oldOpacity = visible.opacity
        cancel()
        self.revision = revision; target = state; contentSize = size; self.timing = timing
        if layoutNeeded || first || resized { host.layoutSubtreeIfNeeded() }
        CATransaction.commit()

        let token = generation
        let finish = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.delegate = nil
                self.moving.layer?.shouldRasterize = false
                completed(revision)
            }
        }
        let commitMotion = { [weak self] in
            guard let self, self.generation == token, let layer = self.moving.layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.apply(state, size: size)
            let changed = oldPosition != layer.position || !CATransform3DEqualToTransform(oldTransform, layer.transform) || oldOpacity != layer.opacity
            if let timing, !resized, changed {
                self.configureRasterization(on: layer, size: size, enabled: rasterizeDuringMotion)
                let animation = self.makeNavigationAnimation(from: (oldPosition, oldTransform, oldOpacity), to: layer, timing: timing)
                let delegate = MotionCompletion(finish)
                self.delegate = delegate; animation.delegate = delegate
                layer.add(animation, forKey: "navigation")
            } else {
                layer.shouldRasterize = false
                finish()
            }
            CATransaction.commit()
        }
        if let sync, timing != nil, !resized {
            sync.enqueue(revision: revision, action: commitMotion)
        } else {
            commitMotion()
        }
    }

    private func configureRasterization(on layer: CALayer, size: CGSize, enabled: Bool) {
        let scale = window?.backingScaleFactor ?? 2
        // 在变换/透明度动画期间将单视口或紧凑图层光栅化为清晰 Retina 纹理，避免为超大跨页长条分配过巨纹理。
        let canRasterize = enabled &&
            size.width > 0 && size.height > 0 &&
            size.width * scale <= 8192 && size.height * scale <= 8192
        if canRasterize {
            layer.rasterizationScale = scale
            layer.shouldRasterize = true
        } else {
            layer.shouldRasterize = false
        }
    }

    /// 构造 position / transform / opacity 联合动画组，并按所在屏幕最高刷新率请求帧率范围。
    private func makeNavigationAnimation(
        from old: (position: CGPoint, transform: CATransform3D, opacity: Float),
        to layer: CALayer,
        timing: LayerMotionTiming
    ) -> CAAnimationGroup {
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: old.position)
        position.toValue = NSValue(point: layer.position)

        let transform = CABasicAnimation(keyPath: "transform")
        transform.fromValue = NSValue(caTransform3D: old.transform)
        transform.toValue = NSValue(caTransform3D: layer.transform)

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = old.opacity
        opacity.toValue = layer.opacity

        let animation = CAAnimationGroup()
        animation.animations = [position, transform, opacity]
        animation.duration = timing.duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: timing.x1, timing.y1, timing.x2, timing.y2)
        if let screen = window?.screen {
            let maximum = Float(screen.maximumFramesPerSecond)
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
        }
        return animation
    }

    /// 将平移量写入 frame.origin / layer.position，线性变换写入仿射矩阵（anchorPoint 固定为左上角），并同步辅助功能可见性。
    private func apply(_ state: LayerMotionState, size: CGSize) {
        moving.frame = CGRect(origin: CGPoint(x: state.transform.tx, y: state.transform.ty), size: size)
        let layer = moving.layer!
        layer.anchorPoint = .zero
        layer.position = moving.frame.origin
        var linear = state.transform
        linear.tx = 0; linear.ty = 0
        layer.setAffineTransform(linear)
        layer.opacity = state.opacity
        moving.setAccessibilityHidden(state.opacity == 0)
    }
}

/// CAAnimation 结束代理：仅在动画完整播放结束（finished == true）而非中途取消时回调。
private final class MotionCompletion: NSObject, CAAnimationDelegate {
    let finished: () -> Void
    init(_ finished: @escaping () -> Void) { self.finished = finished }
    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) { if flag { finished() } }
}
