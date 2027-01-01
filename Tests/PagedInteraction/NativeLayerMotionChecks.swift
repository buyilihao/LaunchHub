import AppKit
import QuartzCore
import SwiftUI

extension PagedInteractionChecks {
    @MainActor static func nativeLayerMotion() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 10, y: 10, width: 400, height: 240),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let view = LayerMotionView(frame: CGRect(x: 0, y: 0, width: 400, height: 240))
        let size = view.bounds.size
        var evaluations = 0
        var completions: [UInt64] = []
        view.host.rootView = AnyView(MotionArtwork { evaluations += 1 })
        view.update(size: size, state: LayerMotionState(), initial: nil, revision: 0, timing: nil) { completions.append($0) }
        try check(completions.isEmpty, "未附着窗口的动画不能提前完成")
        window.contentView = view; window.orderFront(nil)
        defer { view.dismantle(); window.orderOut(nil) }
        func settle(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        settle(0.15)
        try check(completions == [0] && evaluations > 0, "附着窗口后完成初始布局")
        let shifted = LayerMotionState(transform: CGAffineTransform(translationX: -400, y: 0))
        view.update(size: size, state: shifted, initial: nil, revision: 1, timing: .page) { completions.append($0) }
        guard let slide = view.moving.layer?.animation(forKey: "navigation") as? CAAnimationGroup else {
            throw LayoutError.invalid("翻页必须由真实 Core Animation 动画驱动")
        }
        try check(slide.duration == 0.42 && slide.animations?.count == 3, "翻页使用舒缓时长，并在图层上执行位置、缩放和透明度")
        try check(view.moving.frame.origin.x == -400, "原生交互区域一次移动到最终位置")
        if let screen = window.screen {
            try check(slide.preferredFrameRateRange.preferred == Float(screen.maximumFramesPerSecond), "请求窗口所在屏幕的最高刷新率")
        }
        settle(0.04)
        let beforeFrames = evaluations
        settle(0.08)
        try check(evaluations == beforeFrames, "图层插值期间不能逐帧重新求值 SwiftUI 内容")
        guard let visible = view.moving.layer?.presentation()?.position else {
            throw LayoutError.invalid("动画过程中缺少呈现图层")
        }
        try check(visible.x < 0 && visible.x > -400, "动画中间必须有真实插值画面，不能直接跳到终点")
        view.update(size: size, state: LayerMotionState(), initial: nil, revision: 2, timing: .page) { completions.append($0) }
        guard let reversal = view.moving.layer?.animation(forKey: "navigation") as? CAAnimationGroup,
              let position = reversal.animations?.first as? CABasicAnimation,
              let start = position.fromValue as? NSValue else { throw LayoutError.invalid("反向动画缺少起点") }
        try check(abs(start.pointValue.x - visible.x) < 1, "快速反向从当前呈现位置继续，不能跳回旧端点")
        settle(LayerMotionTiming.page.duration + 0.15)
        try check(completions == [0, 2] && view.moving.frame.origin == .zero, "只有最新动画完成可以恢复交互")
        let collapsed = LayerMotionState(transform: CGAffineTransform(translationX: 80, y: 40).scaledBy(x: 0.1, y: 0.1), opacity: 0)
        view.update(size: size, state: collapsed, initial: nil, revision: 3, timing: .folderClose) { completions.append($0) }
        try check(view.moving.layer?.animation(forKey: "navigation")?.duration == 0.24, "文件夹收起使用利落的退出时长")
        settle(0.04)
        view.update(size: size, state: LayerMotionState(), initial: nil, revision: 4, timing: nil) { completions.append($0) }
        settle(0.05)
        try check(completions == [0, 2, 4] && view.moving.layer?.animation(forKey: "navigation") == nil,
                  "关闭动画时立即到达终点，旧动画不能留下回调或阻塞交互")
        let firstCollapsed = LayerMotionState(transform: CGAffineTransform(translationX: 80, y: 40).scaledBy(x: 0.1, y: 0.1), opacity: 0)
        view.update(size: size, state: firstCollapsed, initial: nil, revision: 5, timing: nil) { completions.append($0) }
        settle(0.05)
        let nextCollapsed = LayerMotionState(transform: CGAffineTransform(translationX: 260, y: 180).scaledBy(x: 0.2, y: 0.2), opacity: 0)
        view.update(size: size, state: LayerMotionState(), initial: nextCollapsed, revision: 6, timing: .folderOpen) { completions.append($0) }
        guard let reopen = view.moving.layer?.animation(forKey: "navigation") as? CAAnimationGroup,
              let position = reopen.animations?.first as? CABasicAnimation,
              let start = position.fromValue as? NSValue else { throw LayoutError.invalid("隐藏层复用缺少展开动画起点") }
        try check(abs(start.pointValue.x - nextCollapsed.transform.tx) < 0.001 &&
                  abs(start.pointValue.y - nextCollapsed.transform.ty) < 0.001,
                  "复用已隐藏落定的文件夹图层时，再次展开必须从新文件夹图标位置起始")
        print("PASS: native CAAnimation, display frame-rate preference, no per-frame SwiftUI evaluation, presentation-based reversal, cancellation and retained hidden-layer reopen origin")
    }
}

private struct MotionArtwork: View {
    let evaluated: () -> Void
    var body: some View {
        let _ = evaluated()
        Rectangle().fill(.blue).overlay(Text("Native layer motion")).frame(width: 400, height: 240)
    }
}
