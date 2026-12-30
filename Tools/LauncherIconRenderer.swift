import AppKit

private final class IconRendererResourceMarker: NSObject {}

/// Approved artwork shared by the app, icon generator and Dock plug-in.
@MainActor enum LauncherIconRenderer {
    static func png(_ bitmap: NSBitmapImageRep) throws -> Data {
        // Device RGB is display-dependent. Convert, rather than relabel, before
        // encoding so reloading a PNG preserves the original rendered colours.
        guard let portable = bitmap.converting(to: .sRGB, renderingIntent: .default),
              let data = portable.representation(using: .png, properties: [:]) else { throw IconArtworkError.encoding }
        return data
    }
    private static var sources: [String: NSImage] = [:]
    private static func sourceImage(_ style: IconStyle, appearance: IconAppearance) throws -> NSImage {
        let name = style.assetName(for: appearance)
        if let cached = sources[name] { return cached }
        let bundle = Bundle(for: IconRendererResourceMarker.self)
        guard let root = bundle.resourceURL else { throw IconArtworkError.missingArtwork(bundle.bundlePath) }
        let url = root.appendingPathComponent("IconMasters/\(name).png")
        guard let image = NSImage(contentsOf: url),
              let representation = image.representations.first,
              representation.pixelsWide == 1024, representation.pixelsHigh == 1024 else {
            throw IconArtworkError.missingArtwork(url.path)
        }
        // Masters already carry the macOS 26 squircle tile and shadow at native 1024 canvas.
        image.size = NSSize(width: 1024, height: 1024)
        sources[name] = image
        return image
    }
    static func bitmap(_ style: IconStyle, appearance: IconAppearance = .light, pixels: Int) throws -> NSBitmapImageRep {
        guard pixels > 0, pixels <= 2048,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw IconArtworkError.bitmap }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        context.imageInterpolation = .high
        let artwork = try sourceImage(style, appearance: appearance)
        artwork.draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .sourceOver, fraction: 1)
        return bitmap
    }
}
