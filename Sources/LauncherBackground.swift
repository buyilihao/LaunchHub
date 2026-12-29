// 启动台背景视图与预模糊壁纸渲染管线：始终使用系统桌面壁纸。
// 壁纸在后台线程降采样并预渲染高斯模糊，避免转场动画期间逐帧执行实时模糊着色器。

import SwiftUI
import AppKit
import CoreImage
import ImageIO

/// 在主线程之外一次性渲染降采样、边缘钳位且预模糊的壁纸位图，
/// 使动画过程无需逐帧执行实时 28pt 模糊着色器。
enum WallpaperBlurRenderer {
    static let blurRadius: CGFloat = 28

    /// 背景深度同时驱动模糊强度：0 保持原壁纸，达到深度上限时为完整模糊。
    static func blurRadius(forDimming dimming: Double) -> CGFloat {
        blurRadius * CGFloat(min(max(dimming / AppearanceField.dimming.range.upperBound, 0), 1))
    }
    private static let context = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])

    /// 按目标视口尺寸降采样解码壁纸缩略图，再交由 Core Image 执行裁切与模糊。
    static func render(url: URL, targetSize: CGSize, blurRadius: CGFloat = blurRadius) -> NSImage? {
        guard targetSize.width > 0, targetSize.height > 0,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let maxEdge = max(targetSize.width, targetSize.height)
        let renderScale = min(0.5, 1280 / max(1, maxEdge))
        let outW = max(1, Int((targetSize.width * renderScale).rounded()))
        let outH = max(1, Int((targetSize.height * renderScale).rounded()))
        let thumbnailMax = max(1280, max(outW, outH) * 2)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMax
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return render(cgImage: cgImage, targetSize: targetSize, renderScale: renderScale,
                      outputWidth: outW, outputHeight: outH, blurRadius: blurRadius)
    }

    static func render(cgImage: CGImage, targetSize: CGSize, renderScale: CGFloat? = nil,
                       outputWidth: Int? = nil, outputHeight: Int? = nil,
                       blurRadius: CGFloat = blurRadius) -> NSImage? {
        guard targetSize.width > 0, targetSize.height > 0 else { return nil }
        let scale = renderScale ?? min(0.5, 1280 / max(1, max(targetSize.width, targetSize.height)))
        let outW = outputWidth ?? max(1, Int((targetSize.width * scale).rounded()))
        let outH = outputHeight ?? max(1, Int((targetSize.height * scale).rounded()))
        let input = CIImage(cgImage: cgImage)
        let extent = input.extent
        guard extent.width > 0, extent.height > 0 else { return nil }
        let fillScale = max(CGFloat(outW) / extent.width, CGFloat(outH) / extent.height)
        let scaledWidth = extent.width * fillScale
        let scaledHeight = extent.height * fillScale
        let tx = (CGFloat(outW) - scaledWidth) / 2 - extent.origin.x * fillScale
        let ty = (CGFloat(outH) - scaledHeight) / 2 - extent.origin.y * fillScale
        let outputRect = CGRect(x: 0, y: 0, width: outW, height: outH)
        let fitted = input
            .transformed(by: CGAffineTransform(translationX: tx, y: ty).scaledBy(x: fillScale, y: fillScale))
            .cropped(to: outputRect)
        // 模糊前先做边缘钳位，确保输出图像在屏幕边缘保持完全不透明。
        let blurred = fitted
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(blurRadius * scale))
            .cropped(to: outputRect)
        let outputSpace: CGColorSpace = {
            if let cs = cgImage.colorSpace, cs.model == .rgb, cs.supportsOutput { return cs }
            return CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }()
        guard let rendered = context.createCGImage(blurred, from: outputRect, format: .RGBA8, colorSpace: outputSpace) else {
            return nil
        }
        return NSImage(cgImage: rendered, size: targetSize)
    }
}

/// 仅在可见时解析桌面壁纸 URL（与 WallpaperState 策略一致），
/// 并在后台预模糊，按 (URL, 量化后的视口尺寸) 缓存结果。
@MainActor final class BlurredWallpaperController: ObservableObject {
    private struct RenderKey: Equatable {
        let url: URL
        let width: Int
        let height: Int
        let blur: Int
    }
    @Published private(set) var image: NSImage?
    private var lastScreen: NSScreen?
    private var lastPresented = false
    private var lastSize = CGSize.zero
    private var lastBlur: CGFloat = 0
    private var resolvedURL: URL?
    private var renderedKey: RenderKey?
    private var inFlightKey: RenderKey?
    private var dirty = true
    private var generation: UInt64 = 0
    private let resolve: (NSScreen) -> URL?

    init(resolve: @escaping (NSScreen) -> URL? = { NSWorkspace.shared.desktopImageURL(for: $0) }) {
        self.resolve = resolve
    }

    func update(screen: NSScreen?, presented: Bool, size: CGSize, blur: CGFloat) {
        guard let screen else {
            clear()
            lastPresented = presented
            lastSize = size
            return
        }
        if lastScreen != screen || (presented && !lastPresented) { dirty = true }
        lastScreen = screen
        lastPresented = presented
        lastSize = size
        lastBlur = blur
        refreshIfVisible()
    }

    func invalidate(screen: NSScreen?, presented: Bool, size: CGSize, blur: CGFloat) {
        guard let screen else {
            clear()
            lastPresented = presented
            lastSize = size
            return
        }
        lastScreen = screen
        lastPresented = presented
        lastSize = size
        lastBlur = blur
        dirty = true
        refreshIfVisible()
    }

    private func clear() {
        generation &+= 1
        lastScreen = nil
        resolvedURL = nil
        renderedKey = nil
        inFlightKey = nil
        dirty = true
        if image != nil { image = nil }
    }

    private func refreshIfVisible() {
        guard lastPresented, let screen = lastScreen, lastSize.width > 0, lastSize.height > 0 else { return }
        if dirty {
            dirty = false
            resolvedURL = resolve(screen)
        }
        guard let url = resolvedURL else {
            generation &+= 1
            renderedKey = nil
            inFlightKey = nil
            if image != nil { image = nil }
            return
        }
        // 按 4pt 量化视口尺寸、2pt 量化模糊半径以抑制细微变化导致的重复渲染，通过 generation 丢弃过期异步结果。
        let blur = CGFloat(Int((lastBlur / 2).rounded()) * 2)
        let key = RenderKey(url: url, width: Int((lastSize.width / 4).rounded()) * 4,
                            height: Int((lastSize.height / 4).rounded()) * 4, blur: Int(blur))
        guard renderedKey != key, inFlightKey != key else { return }
        inFlightKey = key
        generation &+= 1
        let token = generation
        let targetSize = lastSize
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // 深度为 0 时不做模糊与降采样，直接展示原始壁纸。
            let rendered = blur <= 0 ? NSImage(contentsOf: url)
                : WallpaperBlurRenderer.render(url: url, targetSize: targetSize, blurRadius: blur)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.inFlightKey = nil
                self.renderedKey = rendered == nil ? nil : key
                self.image = rendered
            }
        }
    }
}

/// 承载预模糊不透明壁纸；未就绪时以纯黑占位，避免窗口透出桌面或额外材质层。
struct LauncherBackgroundView: View {
    let screen: NSScreen?
    let presented: Bool
    let dimming: Double
    let store: Store
    @StateObject private var wallpaper = BlurredWallpaperController()

    private var blur: CGFloat { WallpaperBlurRenderer.blurRadius(forDimming: dimming) }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                if let image = wallpaper.image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                }
                Color.black.opacity(dimming)
            }
            .onChange(of: screen, initial: true) { _, current in
                wallpaper.update(screen: current, presented: presented, size: geometry.size, blur: blur)
            }
            .onChange(of: presented, initial: true) { _, visible in
                wallpaper.update(screen: screen, presented: visible, size: geometry.size, blur: blur)
            }
            .onChange(of: geometry.size, initial: true) { _, size in
                wallpaper.update(screen: screen, presented: presented, size: size, blur: blur)
            }
            .onChange(of: blur) { _, radius in
                wallpaper.update(screen: screen, presented: presented, size: geometry.size, blur: radius)
            }
            // 即使已移出屏幕的 hosting view 推迟下一次 body 更新，可见性变化仍能触达缓存；上述合并更新是幂等的。
            .onReceive(store.$presented.removeDuplicates()) { visible in
                wallpaper.update(screen: store.presentationScreen, presented: visible, size: geometry.size, blur: blur)
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)) { _ in
                wallpaper.invalidate(screen: store.presentationScreen, presented: store.presented, size: geometry.size, blur: blur)
            }
        }
        .ignoresSafeArea()
    }
}
