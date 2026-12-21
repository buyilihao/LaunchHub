// 卸载模式图标抖动视图与删除角标组件：使用 Core Animation 图层提供 GPU 驱动抖动动画。
// 仅在可见卸载态且未启用“减弱动态效果”时挂载动画图层，普通浏览零额外开销。

import AppKit
import QuartzCore
import SwiftUI

/// 上报各应用卸载角标在指定坐标空间中的矩形，供外层手势命中判断使用。
struct UninstallButtonFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { _, new in new }) }
}

/// 卸载模式下由 GPU 驱动的 Core Animation 抖动视图：零主线程逐帧开销，
/// 并支持原生 60/120Hz 屏幕刷新率，替代每个图标独立 30Hz TimelineView。
final class WiggleIconLayerView: NSView {
    let imageLayer = CALayer()
    private var phase: Double = 0
    private var iconSize: CGFloat = 0
    private var imageIdentity: ObjectIdentifier?
    private var imageRevision: UInt64 = 0
    private var shadowed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = false
        imageLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.magnificationFilter = .trilinear
        imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    // 透传命中测试，确保不拦截外层网格手势与卸载角标点击。
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = shadowed ? iconSize * AppArtwork.shadowedCanvasRatio : iconSize
        imageLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        imageLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            imageLayer.contentsScale = window?.backingScaleFactor ?? 2
            startWiggle()
        } else {
            stopWiggle()
        }
    }

    @MainActor func configure(app: Application, size: CGFloat, phase: Double) {
        self.phase = phase
        let identity = ObjectIdentifier(app.icon)
        let sizeChanged = iconSize != size
        iconSize = size
        if imageIdentity != identity || imageRevision != app.iconRevision {
            imageIdentity = identity
            imageRevision = app.iconRevision
            if let baked = AppArtwork.shadowedIcon(for: app),
               let cgImage = baked.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                shadowed = true
                imageLayer.contents = cgImage
            } else {
                shadowed = false
                var proposed = NSRect(x: 0, y: 0, width: size, height: size)
                imageLayer.contents = app.icon.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
            }
        }
        if sizeChanged { needsLayout = true; layoutSubtreeIfNeeded() }
        if window != nil && imageLayer.animation(forKey: "wiggle") == nil {
            startWiggle()
        }
    }

    func startWiggle() {
        let animation = CABasicAnimation(keyPath: "transform.rotation.z")
        let angle = 1.5 * .pi / 180
        animation.fromValue = -angle
        animation.toValue = angle
        animation.duration = 0.112
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.timeOffset = phase / 28.0
        animation.isRemovedOnCompletion = false
        if let screen = window?.screen {
            let maximum = Float(screen.maximumFramesPerSecond)
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
        }
        imageLayer.add(animation, forKey: "wiggle")
    }

    func stopWiggle() {
        imageLayer.removeAnimation(forKey: "wiggle")
    }
}

private struct WiggleIconArtwork: NSViewRepresentable {
    let app: Application
    let size: CGFloat
    let phase: Double

    func makeNSView(context: Context) -> WiggleIconLayerView {
        let view = WiggleIconLayerView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.configure(app: app, size: size, phase: phase)
        return view
    }
    func updateNSView(_ view: WiggleIconLayerView, context: Context) {
        view.configure(app: app, size: size, phase: phase)
    }
    static func dismantleNSView(_ view: WiggleIconLayerView, coordinator: ()) {
        view.stopWiggle()
        view.imageLayer.contents = nil
    }
}

struct UninstallIcon: View {
    let app: Application
    let name: String
    let size: Double
    let active: Bool
    var motionVisible = true
    var frameSpace: AnyHashable = "launcher"
    let uninstall: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Group {
            // 普通浏览态不创建单图标动画图层或调度器；
            // 仅在可见的卸载模式下创建 Core Animation 抖动图层。
            if active && motionVisible && !reduceMotion {
                let phase = Double(app.id.utf8.reduce(0) { ($0 + Int($1)) % 17 }) / 17 * .pi
                WiggleIconArtwork(app: app, size: size, phase: phase)
            } else { artwork }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .topLeading) {
            if active {
                Button(action: uninstall) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.8)).frame(width: 24, height: 24)
                        .background(.white.opacity(0.95), in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("卸载“\(name)”")
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: UninstallButtonFrames.self, value: [app.id: proxy.frame(in: .named(frameSpace))])
                    })
                    .offset(x: -5, y: -5)
            }
        }
    }
    @ViewBuilder private var artwork: some View {
        if let shadowed = AppArtwork.shadowedIcon(for: app) {
            let padded = size * AppArtwork.shadowedCanvasRatio
            Image(nsImage: shadowed)
                .resizable()
                .interpolation(.high)
                .frame(width: padded, height: padded)
                .frame(width: size, height: size)
        } else {
            Image(nsImage: app.icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: size, height: size).shadow(color: .black.opacity(0.22), radius: 5, y: 4)
        }
    }
}
