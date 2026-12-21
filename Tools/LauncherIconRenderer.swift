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
    private static var sources: [IconStyle: NSImage] = [:]
    private static func sourceImage(_ style: IconStyle) throws -> NSImage {
        if let cached = sources[style] { return cached }
        let bundle = Bundle(for: IconRendererResourceMarker.self)
        guard let root = bundle.resourceURL else { throw IconArtworkError.missingArtwork(bundle.bundlePath) }
        let url = root.appendingPathComponent("IconMasters/\(style.rawValue).png")
        guard let image = NSImage(contentsOf: url), image.size == NSSize(width: 1254, height: 1254) else {
            throw IconArtworkError.missingArtwork(url.path)
        }
        sources[style] = image
        return image
    }
    static func bitmap(_ style: IconStyle, pixels: Int) throws -> NSBitmapImageRep {
        guard pixels > 0, pixels <= 2048,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw IconArtworkError.bitmap }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        context.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let artwork = try sourceImage(style)
        // Use the standard macOS mask to keep the four approved keycaps at the
        // same optical size and exclude cutout fringe outside the rounded tile.
        let shell = NSBezierPath(roundedRect: NSRect(x: 80, y: 80, width: 864, height: 864), xRadius: 190, yRadius: 190)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 16; shadow.shadowOffset = NSSize(width: 0, height: -8); shadow.set()
        NSColor(white: 0.88, alpha: 1).setFill(); shell.fill()
        NSGraphicsContext.restoreGraphicsState()
        shell.addClip()
        context.imageInterpolation = .high
        let crop: CGRect
        // Approved 1254-pixel masters, crop coordinates measured from top-left.
        switch style {
        case .original: crop = CGRect(x: 100, y: 114, width: 1058, height: 1032)
        case .brand: crop = CGRect(x: 137, y: 149, width: 980, height: 936)
        case .classic: crop = CGRect(x: 126, y: 143, width: 1003, height: 965)
        case .rocket: crop = CGRect(x: 110, y: 122, width: 1044, height: 1004)
        }
        let source = CGRect(x: crop.minX, y: artwork.size.height - crop.maxY, width: crop.width, height: crop.height)
        artwork.draw(in: CGRect(x: 80, y: 80, width: 864, height: 864), from: source, operation: .sourceOver, fraction: 1)
        return bitmap
    }
}
