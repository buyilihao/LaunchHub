import AppKit
import Combine
import SwiftUI

extension GridInteractionChecks {
    @MainActor static func geometry() throws {
        let size = CGSize(width: 600, height: 400)
        let scale = RenderScale(scale: 1.08).effectValue(size: size)
        try check(abs(300 * scale.m11 + scale.m31 - 300) < 0.0001 && abs(200 * scale.m22 + scale.m32 - 200) < 0.0001, "动画缩放必须保持视图中心不动")
        let identity = RenderScale(scale: 1).effectValue(size: size)
        try check(identity.isIdentity, "动画结束后不得残留缩放或平移")
        let translation = RenderTranslation(offset: CGSize(width: -600, height: 25)).effectValue(size: size)
        try check(translation.m11 == 1 && translation.m22 == 1 && translation.m31 == -600 && translation.m32 == 25, "翻页和排序的渲染变换保持准确位移和原始尺寸")
        let pageLayout = PageGridLayout(columns: 3, width: 600, rowHeight: 100)
        try check(pageLayout.frame(at: 0) == CGRect(x: 0, y: 0, width: 192, height: 100), "分页网格首格保持固定尺寸")
        try check(pageLayout.frame(at: 2).maxX == 600 && pageLayout.frame(at: 3).origin == CGPoint(x: 0, y: 100), "分页网格保持列间距和换行位置")
        try check(pageLayout.frame(at: 4).width == pageLayout.frame(at: 0).width, "末行不足一行也不能拉宽图标单元")
        let iconRect = CGRect(x: 100, y: 200, width: 100, height: 100)
        let firstThumb = AppArtwork.thumbnailFrame(index: 0, in: iconRect)
        try check(abs(firstThumb.minX - 117.2) < 0.001 && abs(firstThumb.minY - 217.2) < 0.001 && abs(firstThumb.width - 20.8) < 0.001,
                  "拖入落点与文件夹首个缩略图一致")
        let ninthThumb = AppArtwork.thumbnailFrame(index: 8, in: iconRect)
        try check(abs(ninthThumb.minX - 162) < 0.001 && abs(ninthThumb.minY - 262) < 0.001 && abs(ninthThumb.width - 20.8) < 0.001,
                  "第九个缩略图落点正确")
        try check(AppArtwork.thumbnailFrame(index: 9, in: iconRect).size == .zero, "不在预览中的成员缩入文件夹中心")
        let viewport = CGRect(x: 0, y: 0, width: 800, height: 500)
        let pageClip = PageViewportClip(verticalOverflow: FolderDropAppearance.verticalOverflow(iconSize: 120)).path(in: viewport)
        for rect in [CGRect(x: 100, y: 0, width: 120, height: 120), CGRect(x: 100, y: 380, width: 120, height: 120)] {
            let expanded = FolderDropAppearance.expanded(rect)
            try check(pageClip.contains(CGPoint(x: expanded.midX, y: expanded.minY)) && pageClip.contains(CGPoint(x: expanded.midX, y: expanded.maxY)), "首尾行放大的拖入目标不能被分页上下边界裁剪")
        }
        try check(!pageClip.contains(CGPoint(x: -1, y: 250)) && !pageClip.contains(CGPoint(x: 801, y: 250)), "上下动画余量不能露出相邻页")
        let destination = CGRect(x: 120, y: 360, width: 1680, height: 340)
        for source in [CGRect(x: 180, y: 120, width: 110, height: 110), CGRect(x: 1600, y: 750, width: 110, height: 110)] {
            let collapsed = FolderPanelTransform.transform(progress: 0, source: source, destination: destination, size: CGSize(width: 1920, height: 1080))
            let center = CGPoint(x: destination.midX, y: destination.midY).applying(collapsed)
            try check(abs(center.x - source.midX) < 0.001 && abs(center.y - source.midY) < 0.001, "开合端点必须回到实际文件夹图标中心")
            try check(abs(destination.width * collapsed.a - source.width) < 0.001 && collapsed.a == collapsed.d, "缩放保持图标比例且收回到源宽度")
            let expanded = FolderPanelTransform.transform(progress: 1, source: source, destination: destination, size: CGSize(width: 1920, height: 1080))
            try check(expanded.isIdentity, "展开终点不得留下坐标偏移")
            let middle = FolderPanelTransform.transform(progress: 0.5, source: source, destination: destination, size: CGSize(width: 1920, height: 1080))
            let midpoint = CGPoint(x: destination.midX, y: destination.midY).applying(middle)
            try check(abs(midpoint.x - (source.midX + destination.midX) / 2) < 0.001, "中间进度沿相同空间路径连续移动")
        }
    }
}
