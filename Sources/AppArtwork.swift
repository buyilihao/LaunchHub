// 应用图标与文件夹缩略图渲染工具：提供离屏光栅化、预烘焙阴影缓存、文件夹 3×3 合成及主色相排序计算。
// 通过后台预解码为平铺 BGRA8 位图，避免翻页动画期间触发主线程 IconServices XPC 或大图解码卡顿。
import AppKit

private final class ShadowedIconCache: @unchecked Sendable {
    let storage: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 400
        return cache
    }()
}

@MainActor enum AppArtwork {
    /// 预解码应用图标的目标像素边长（覆盖最大 140pt @2x 尺寸）。
    nonisolated static let decodedIconPixels = 280
    /// 预烘焙阴影画布标准尺寸：240px 图标居中绘制于 304px 画布（每侧留白 32px 容纳投影）。
    nonisolated static let shadowedIconPixels = 240
    nonisolated static let shadowedPadPixels = 32
    nonisolated static let shadowedCanvasPixels = shadowedIconPixels + shadowedPadPixels * 2
    nonisolated static let shadowedCanvasRatio: CGFloat = CGFloat(shadowedCanvasPixels) / CGFloat(shadowedIconPixels)
    nonisolated private static let shadowedCache = ShadowedIconCache()

    /// 将图标柔和投影一次性预烘焙为平铺 BGRA8 位图，避免滑动/淡入淡出翻页时逐帧执行透明通道阴影模糊。
    /// 缓存键基于对象标识、修订号与修改时间，不额外强引用原始 `app.icon`。
    static func shadowedIcon(for app: Application) -> NSImage? {
        shadowedIcon(icon: app.icon, revision: app.iconRevision, modified: app.iconModified)
    }

    /// 可在后台线程调用：按缓存键直接复用已烘焙阴影，避免首次展开文件夹时在主线程集中烘焙全部图标。
    nonisolated static func shadowedIcon(icon: NSImage, revision: UInt64, modified: Date?) -> NSImage? {
        let modifiedValue = modified?.timeIntervalSinceReferenceDate ?? -1
        let key = "\(ObjectIdentifier(icon))-\(revision)-\(modifiedValue)" as NSString
        if let cached = shadowedCache.storage.object(forKey: key) { return cached }
        var proposed = NSRect(x: 0, y: 0, width: CGFloat(shadowedIconPixels) / 2, height: CGFloat(shadowedIconPixels) / 2)
        let hints: [NSImageRep.HintKey: Any] = [.ctm: AffineTransform(scale: 2)]
        guard let cgImage = icon.cgImage(forProposedRect: &proposed, context: nil, hints: hints) else {
            return nil
        }
        let colorSpace: CGColorSpace = {
            if let cs = cgImage.colorSpace, cs.model == .rgb, cs.supportsOutput { return cs }
            return CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let canvas = shadowedCanvasPixels
        guard let ctx = CGContext(data: nil, width: canvas, height: canvas,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: bitmapInfo) else { return nil }
        ctx.interpolationQuality = .high
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 10, color: CGColor(gray: 0, alpha: 0.22))
        let srcW = CGFloat(cgImage.width), srcH = CGFloat(cgImage.height)
        if srcW > 0, srcH > 0 {
            let box = CGFloat(shadowedIconPixels)
            let scale = min(box / srcW, box / srcH)
            let drawW = srcW * scale, drawH = srcH * scale
            let pad = CGFloat(shadowedPadPixels)
            ctx.draw(cgImage, in: CGRect(x: pad + (box - drawW) / 2, y: pad + (box - drawH) / 2,
                                         width: drawW, height: drawH))
        }
        guard let rendered = ctx.makeImage() else { return nil }
        let result = NSImage(cgImage: rendered, size: NSSize(width: CGFloat(canvas) / 2, height: CGFloat(canvas) / 2))
        shadowedCache.storage.setObject(result, forKey: key)
        return result
    }

    /// 在后台并发预热一批图标的烘焙阴影；缓存已命中的条目直接跳过，结果不绑定原始图标引用。
    nonisolated static func prewarmShadowedIcons(_ targets: [(icon: NSImage, revision: UInt64, modified: Date?)]) {
        guard !targets.isEmpty else { return }
        if targets.count <= 2 {
            for target in targets {
                _ = shadowedIcon(icon: target.icon, revision: target.revision, modified: target.modified)
            }
        } else {
            let items = targets
            DispatchQueue.concurrentPerform(iterations: items.count) { index in
                let target = items[index]
                _ = shadowedIcon(icon: target.icon, revision: target.revision, modified: target.modified)
            }
        }
    }

    /// 在非主线程获取并光栅化应用图标为预乘 BGRA8 位图，防止首次显示时同步 IconServices XPC 或 1024px ICNS 解码阻塞动画。
    nonisolated static func decodedIcon(forFile path: String, pixelSize: Int = decodedIconPixels) -> NSImage {
        rasterized(NSWorkspace.shared.icon(forFile: path), pixelSize: pixelSize)
    }

    /// 将图像光栅化到指定像素边长的平铺 BGRA8 位图，并优先保留原图 RGB 输出色域。
    nonisolated static func rasterized(_ image: NSImage, pixelSize: Int = decodedIconPixels) -> NSImage {
        guard pixelSize > 0 else { return image }
        let pointSize = CGFloat(pixelSize) / 2
        var proposed = NSRect(x: 0, y: 0, width: pointSize, height: pointSize)
        let hints: [NSImageRep.HintKey: Any] = [.ctm: AffineTransform(scale: 2)]
        guard let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: hints) else {
            return image
        }
        let colorSpace: CGColorSpace = {
            if let cs = cgImage.colorSpace, cs.model == .rgb, cs.supportsOutput { return cs }
            return CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: nil, width: pixelSize, height: pixelSize,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: bitmapInfo) else {
            return NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
        }
        ctx.interpolationQuality = .high
        let srcW = CGFloat(cgImage.width), srcH = CGFloat(cgImage.height)
        if srcW > 0, srcH > 0 {
            let scale = min(CGFloat(pixelSize) / srcW, CGFloat(pixelSize) / srcH)
            let drawW = srcW * scale, drawH = srcH * scale
            ctx.draw(cgImage, in: CGRect(x: (CGFloat(pixelSize) - drawW) / 2,
                                         y: (CGFloat(pixelSize) - drawH) / 2,
                                         width: drawW, height: drawH))
        }
        guard let flat = ctx.makeImage() else {
            return NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
        }
        return NSImage(cgImage: flat, size: NSSize(width: pointSize, height: pointSize))
    }

    /// 文件夹缩略图与拖放落位动画共用的左上角坐标系位置计算。
    static func thumbnailFrame(index: Int, in frame: CGRect) -> CGRect {
        // 超出 3×3 可见预览的成员向中心点收束消失。
        guard index < 9 else { return CGRect(x: frame.midX, y: frame.midY, width: 0, height: 0) }
        let slot = index
        return CGRect(x: frame.minX + frame.width * CGFloat(172 + (slot % 3) * 224) / 1000,
                              y: frame.minY + frame.height * CGFloat(172 + (slot / 3) * 224) / 1000,
                              width: frame.width * 0.208, height: frame.height * 0.208)
    }
    /// 合成 2x 分辨率的轻磨砂圆角文件夹图标，最多绘制前 9 个应用缩略图。
    static func folder(icons: [NSImage?]) -> NSImage {
        let scale: CGFloat = 2
        let pixels = Int(100 * scale)
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: bitmapInfo) else {
            return NSImage(size: NSSize(width: 100, height: 100))
        }
        ctx.scaleBy(x: scale, y: scale)
        ctx.interpolationQuality = .high
        // 内容区收束到画布 80%（每侧留白 10pt），与应用图标（ICNS 图形约占画布 80%）的视觉尺寸保持一致。
        let box = CGRect(x: 10, y: 10, width: 80, height: 80)
        let background = CGPath(roundedRect: box, cornerWidth: 18.4, cornerHeight: 18.4, transform: nil)
        let tint: (CGFloat) -> CGColor = { alpha in
            CGColor(colorSpace: colorSpace, components: [1, 1, 1, alpha]) ?? CGColor(red: 1, green: 1, blue: 1, alpha: alpha)
        }
        ctx.saveGState()
        ctx.addPath(background)
        ctx.clip()
        if let fill = CGGradient(colorsSpace: colorSpace, colors: [tint(0.26), tint(0.09)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(fill, start: CGPoint(x: box.midX, y: box.maxY),
                                   end: CGPoint(x: box.midX, y: box.minY), options: [])
        }
        let highlight = CGPoint(x: box.minX + box.width * 0.28, y: box.minY + box.height * 0.82)
        if let glow = CGGradient(colorsSpace: colorSpace, colors: [tint(0.20), tint(0)] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(glow, startCenter: highlight, startRadius: 0,
                                   endCenter: highlight, endRadius: box.width * 0.58, options: [])
        }
        ctx.addPath(background)
        ctx.setLineWidth(1.2)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        if let rim = CGGradient(colorsSpace: colorSpace, colors: [tint(0.48), tint(0.14)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(rim, start: CGPoint(x: box.minX, y: box.maxY),
                                   end: CGPoint(x: box.maxX, y: box.minY), options: [])
        }
        ctx.restoreGState()
        let hints: [NSImageRep.HintKey: Any] = [.ctm: AffineTransform(scale: scale)]
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.6), blur: 1.4,
                      color: CGColor(colorSpace: colorSpace, components: [0, 0, 0, 0.24]) ?? CGColor(gray: 0, alpha: 0.24))
        for (index, icon) in icons.prefix(9).enumerated() {
            guard let icon else { continue }
            var proposed = NSRect(x: 0, y: 0, width: 26, height: 26)
            guard let cgImage = icon.cgImage(forProposedRect: &proposed, context: nil, hints: hints) else { continue }
            let x = 10 + CGFloat(9 + (index % 3) * 28) * 0.8, y = 10 + CGFloat(65 - (index / 3) * 28) * 0.8
            ctx.draw(cgImage, in: CGRect(x: x, y: y, width: 20.8, height: 20.8))
        }
        ctx.restoreGState()
        guard let rendered = ctx.makeImage() else { return NSImage(size: NSSize(width: 100, height: 100)) }
        return NSImage(cgImage: rendered, size: NSSize(width: 100, height: 100))
    }
    /// 将图标缩放至 32×32 并还原预乘 alpha 后交由 IconColorRank 计算颜色排序值。
    static func colorRank(_ image: NSImage) throws -> Double {
        var rect = NSRect(x: 0, y: 0, width: 32, height: 32)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { throw LayoutError.invalid("无法解码应用图标") }
        var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
        try pixels.withUnsafeMutableBytes { buffer in
                                           guard let context = CGContext(data: buffer.baseAddress, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw LayoutError.invalid("无法创建图标颜色分析上下文") }
                                           context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 32, height: 32))
                                          }
        for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] > 0 {
            let alpha = Int(pixels[index + 3])
            for component in 0..<3 { pixels[index + component] = UInt8(min(255, Int(pixels[index + component]) * 255 / alpha)) }
        }
        return try IconColorRank.value(rgba: pixels)
    }
}

/// 按应用 ID 缓存图标颜色排序值，结合弱引用、修改时间与修订号判定缓存命中。
@MainActor struct ArtworkColorCache {
    private struct Entry {
        weak var image: NSImage?
        let modified: Date?
        let revision: UInt64
        let value: Double
    }
    private var entries: [String: Entry] = [:]
    mutating func retain(_ ids: Set<String>) { entries = entries.filter { ids.contains($0.key) } }
    mutating func value(for id: String, image: NSImage, modified: Date?, revision: UInt64 = 0,
                        analyze: @MainActor (NSImage) throws -> Double = AppArtwork.colorRank) throws -> Double {
        if let entry = entries[id], entry.image === image, entry.modified == modified, entry.revision == revision { return entry.value }
        let value = try analyze(image)
        entries[id] = Entry(image: image, modified: modified, revision: revision, value: value)
        return value
    }
}
