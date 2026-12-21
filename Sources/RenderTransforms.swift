// 渲染层几何变换特效（GeometryEffect）：配合 ignoredByLayout() 实现纯视觉位移与缩放，不扰动布局测量坐标。

import SwiftUI

/// 配合 ignoredByLayout() 使用：仅在渲染层动画移动像素，同时保持网格测量几何停留在落定位置供原生交互门控使用。
struct RenderTranslation: GeometryEffect {
    var offset: CGSize
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(offset.width, offset.height) }
        set { offset = CGSize(width: newValue.first, height: newValue.second) }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: offset.width, y: offset.height))
    }
}

/// 绕视图几何中心等比缩放的纯渲染层投影特效（同样用于 ignoredByLayout() 场景）。
struct RenderScale: GeometryEffect {
    var scale: CGFloat
    var animatableData: CGFloat {
        get { scale }
        set { scale = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: size.width * (1 - scale) / 2,
                                             y: size.height * (1 - scale) / 2)
            .scaledBy(x: scale, y: scale))
    }
}
