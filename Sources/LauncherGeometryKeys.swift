// 启动台命中区域模型与 SwiftUI PreferenceKey 定义：在 "launcher" 坐标系中向上汇总图标、单元格、页码点与控件边界。

import SwiftUI

/// 将可见图标与下方标题拆分为独立命中目标，单元格内边距与图文间距归属启动台背景；与 SwiftUI 悬停和右键菜单共享。
struct TileHitArea: Equatable {
    var regions: [CGRect]
    init(bounds: CGRect, iconSize: CGFloat, spacing: CGFloat = 10) {
        regions = [CGRect(x: bounds.midX - iconSize / 2, y: bounds.minY, width: iconSize, height: iconSize)]
        let labelY = bounds.minY + iconSize + spacing
        if bounds.maxY > labelY {
            regions.append(CGRect(x: bounds.minX, y: labelY, width: bounds.width, height: bounds.maxY - labelY))
        }
    }
    func contains(_ point: CGPoint) -> Bool { regions.contains { $0.contains(point) } }
    func intersects(_ rect: CGRect) -> Bool { regions.contains { $0.intersects(rect) } }
    func offsetBy(dx: CGFloat, dy: CGFloat) -> Self {
        var result = self
        result.regions = regions.map { $0.offsetBy(dx: dx, dy: dy) }
        return result
    }
}

/// 供 SwiftUI contentShape 使用的复合命中形状，使悬停与右键菜单热区与底层指针命中一致。
struct TileHitShape: Shape {
    let iconSize: CGFloat
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for region in TileHitArea(bounds: rect, iconSize: iconSize).regions { path.addRect(region) }
        return path
    }
}

// 以下 PreferenceKey 均在名为 "launcher" 的坐标系中收集几何，供原生指针交互层消费。

struct TileFrames: PreferenceKey {
    static var defaultValue: [String: TileHitArea] = [:]
    static func reduce(value: inout [String: TileHitArea], nextValue: () -> [String: TileHitArea]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct CellFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct PageFrames: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct GridViewportBounds: PreferenceKey {
    static var defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() { value = next }
    }
}

struct FolderPanelBounds: PreferenceKey {
    static var defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if let next = nextValue() { value = next }
    }
}

struct LauncherControlFrames: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

extension View {
    /// 上报控件在 "launcher" 坐标系中的边界，避免被交互层当作背景点击吞掉。
    func launcherControl() -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: LauncherControlFrames.self, value: [proxy.frame(in: .named("launcher"))])
        })
    }
}
