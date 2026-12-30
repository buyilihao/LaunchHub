// 应用图标素材加载器：按 IconStyle 与明暗外观从资源包读取预渲染的 512px PNG 图标并校验像素尺寸。
// 仅负责运行时资源加载，图标母版与绘制逻辑留在构建工具侧。

import AppKit

/// 应用图标加载与校验错误类型。
enum IconArtworkError: LocalizedError {
    case bitmap, encoding
    case missingArtwork(String)
    var errorDescription: String? {
        switch self {
        case .bitmap: return "无法创建应用图标绘图上下文"
        case .encoding: return "无法编码应用图标"
        case .missingArtwork(let path): return "无法读取应用图标素材：\(path)"
        }
    }
}

extension IconAppearance {
    /// 根据 AppKit 外观解析明暗图标变体，无法判定时回退浅色。
    init(resolving appearance: NSAppearance?) {
        self = appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }
}

/// 用于通过 Bundle(for:) 定位当前模块资源包的标记类。
private final class IconResourceMarker: NSObject {}

/// 运行时仅加载预渲染的 512px 图标素材；大尺寸母版与绘制代码归属构建工具，
/// 不随主应用或常驻 Dock 插件分发。
@MainActor enum LauncherIcon {
    static func image(_ style: IconStyle, appearance: IconAppearance, pixels: Int = 512) throws -> NSImage {
        guard pixels == 512 else { throw IconArtworkError.bitmap }
        let bundle = Bundle(for: IconResourceMarker.self)
        guard let root = bundle.resourceURL else { throw IconArtworkError.missingArtwork(bundle.bundlePath) }
        let url = root.appendingPathComponent("Icons/\(style.assetName(for: appearance)).png")
        guard let image = NSImage(contentsOf: url),
              let representation = image.representations.first,
              representation.pixelsWide == pixels, representation.pixelsHigh == pixels else {
            throw IconArtworkError.missingArtwork(url.path)
        }
        image.size = NSSize(width: pixels, height: pixels)
        return image
    }
}
