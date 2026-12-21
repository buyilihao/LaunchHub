// 框选矩形独立状态与视觉遮罩层：将高频指针拖拽坐标隔离在轻量浮层内。
// 避免框选过程中触发 LauncherView 主视图及页面网格重建。

import SwiftUI

/// 仅发布当前框选矩形的可观察对象，矩形未变化时跳过通知。
@MainActor final class MarqueeVisualState: ObservableObject {
    @Published private(set) var rect: CGRect?

    func update(_ rect: CGRect?) {
        if self.rect != rect { self.rect = rect }
    }
}

/// 指针坐标变化仅驱动此框选遮罩层刷新，绝不影响页面内容。
struct MarqueeOverlay: View {
    @ObservedObject var visual: MarqueeVisualState

    var body: some View {
        if let rect = visual.rect {
            Rectangle().fill(Color.accentColor.opacity(0.18))
                .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY).allowsHitTesting(false)
        }
    }
}
