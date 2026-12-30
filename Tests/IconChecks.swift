import AppKit

@main struct IconChecks {
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run(); print("PASS: icon rendering, appearance variants, transparent bounds, distinct artwork, lazy loading, migration, persistence and rollback") }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let runtime = directory.appendingPathComponent("Icons")
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
        try check(IconAppearance(resolving: NSAppearance(named: .darkAqua)) == .dark, "深色外观解析")
        try check(IconAppearance(resolving: NSAppearance(named: .aqua)) == .light, "浅色外观解析")
        try check(IconAppearance(resolving: nil) == .light, "未知外观回退浅色")
        let pairs = IconStyle.allCases.flatMap { style in IconAppearance.allCases.map { (style, $0) } }
        var renderedByAsset: [String: Data] = [:]
        var saved512: [String: NSBitmapImageRep] = [:]
        let sheet = NSImage(size: NSSize(width: 256 * pairs.count, height: 256))
        sheet.lockFocus()
        for (index, pair) in pairs.enumerated() {
            let (style, appearance) = pair
            let asset = style.assetName(for: appearance)
            let bitmap = try LauncherIconRenderer.bitmap(style, appearance: appearance, pixels: 256)
            try check(bitmap.pixelsWide == 256 && bitmap.pixelsHigh == 256, "图标尺寸错误")
            try check(bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0, "圆角外应透明")
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw IconArtworkError.encoding }
            if let existing = renderedByAsset[asset] {
                try check(existing == png, "同一素材在不同外观下应渲染一致：\(asset)")
            } else {
                renderedByAsset[asset] = png
                let runtimeBitmap = try LauncherIconRenderer.bitmap(style, appearance: appearance, pixels: 512)
                let runtimePNG = try LauncherIconRenderer.png(runtimeBitmap)
                try runtimePNG.write(to: runtime.appendingPathComponent("\(asset).png"))
                saved512[asset] = runtimeBitmap
            }
            let loaded = try LauncherIcon.image(style, appearance: appearance)
            try check(loaded.size == NSSize(width: 512, height: 512), "运行时加载预渲染尺寸")
            // Compare both NSImage display paths. Reading device-RGB bitmap
            // channels directly is not equivalent to AppKit's colour-managed
            // image representation on a wide-gamut/HDR display.
            guard let runtimeBitmap = saved512[asset] else { throw IconArtworkError.encoding }
            let original = NSImage(size: NSSize(width: 512, height: 512)); original.addRepresentation(runtimeBitmap)
            guard let tiff = loaded.tiffRepresentation, let decoded = NSBitmapImageRep(data: tiff),
                  let originalTIFF = original.tiffRepresentation, let expectedBitmap = NSBitmapImageRep(data: originalTIFF) else { throw IconArtworkError.encoding }
            for (x,y) in [(0,0),(40,40),(128,128),(256,256),(384,384)] {
                guard let expected = expectedBitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB),
                      let actual = decoded.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) else { throw IconArtworkError.encoding }
                try check(abs(expected.redComponent-actual.redComponent)<0.01 && abs(expected.greenComponent-actual.greenComponent)<0.01 && abs(expected.blueComponent-actual.blueComponent)<0.01 && abs(expected.alphaComponent-actual.alphaComponent)<0.01, "预渲染像素保持原图 \(style)/\(appearance) [\(x),\(y)] expected=\(expected) actual=\(actual)")
            }
            let image = NSImage(size: NSSize(width: 256, height: 256)); image.addRepresentation(bitmap)
            image.draw(in: NSRect(x: index * 256, y: 0, width: 256, height: 256))
        }
        sheet.unlockFocus()
        try check(Set(renderedByAsset.keys) == ["classic", "classic_dark", "apps", "apps_dark", "rocket"], "六种样式外观组合对应五种素材")
        try check(renderedByAsset["classic"] != renderedByAsset["classic_dark"], "经典图标的深色变体必须不同")
        try check(renderedByAsset["apps"] != renderedByAsset["apps_dark"], "应用图标的深色变体必须不同")
        try check(IconStyle.rocket.assetName(for: .light) == "rocket" && IconStyle.rocket.assetName(for: .dark) == "rocket", "火箭图标黑白共用同一素材")
        try check(Layout().iconStyle == .classic, "默认图标样式为经典")
        for style in IconStyle.allCases {
            var layout = Layout(); layout.iconStyle = style
            let data = try JSONEncoder().encode(layout)
            try check(try JSONDecoder().decode(Layout.self, from: data).validated().iconStyle == style, "图标样式保存往返")
        }
        try lazyPreviews(directory)
        if CommandLine.arguments.count > 2 {
            guard let tiff = sheet.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:]) else { throw IconArtworkError.encoding }
            try png.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
        let path = directory.appendingPathComponent("preference.json")
        try check(try IconStyle.read(from: path) == .classic, "新安装默认经典图标")
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Layout())) as! [String: Any]
        old.removeValue(forKey: "iconStyle")
        let oldData = try JSONSerialization.data(withJSONObject: old); try oldData.write(to: path)
        try check(try IconStyle.read(from: path) == .classic, "Dock 读取旧布局的默认值一致")
        try check(try JSONDecoder().decode(Layout.self, from: oldData).iconStyle == .classic, "应用读取旧布局的默认值一致")
        for legacy in ["original", "brand"] {
            old["iconStyle"] = legacy
            let legacyData = try JSONSerialization.data(withJSONObject: old); try legacyData.write(to: path)
            try check(try IconStyle.read(from: path) == .classic, "Dock 迁移旧图标 \(legacy) 为经典")
            try check(try JSONDecoder().decode(Layout.self, from: legacyData).iconStyle == .classic, "应用迁移旧图标 \(legacy) 为经典")
        }
        old["iconStyle"] = "unknown"; try JSONSerialization.data(withJSONObject: old).write(to: path)
        var rejected = false
        do { _ = try IconStyle.read(from: path) } catch { rejected = true }
        try check(rejected, "未知图标不能静默使用默认值")
        let store = Store(stateURL: directory.appendingPathComponent("layout.json"))
        var transitions: [IconStyle] = []; var notifications = 0
        store.onIconStyleChange = { transitions.append($0) }
        store.onIconStyleSaved = { notifications += 1 }
        try store.updateIconStyle(.rocket)
        try check(Store(stateURL: store.stateURL).layout.iconStyle == .rocket && transitions == [.rocket] && notifications == 1, "写盘成功后通知 Dock")
        store.onIconStyleChange = { if $0 == .apps { throw LayoutError.invalid("render failed") } }
        do { try store.updateIconStyle(.apps); throw LayoutError.invalid("渲染失败被吞掉") }
        catch { try check(error.localizedDescription.contains("render failed"), "保留渲染诊断") }
        try check(store.layout.iconStyle == .rocket && notifications == 1, "失败不能改保存状态或通知 Dock")
        let blocked = directory.appendingPathComponent("blocked"); try Data("file".utf8).write(to: blocked)
        let broken = Store(stateURL: blocked.appendingPathComponent("layout.json"))
        transitions = []; broken.onIconStyleChange = { transitions.append($0) }
        broken.onIconStyleSaved = { notifications += 1 }
        do { try broken.updateIconStyle(.apps); throw LayoutError.invalid("write failure lost") }
        catch { try check(transitions == [.apps, .classic] && broken.layout.iconStyle == .classic && notifications == 1, "写盘失败回滚运行图标且不通知 Dock") }
    }

    @MainActor static func lazyPreviews(_ directory: URL) throws {
        let store = Store(stateURL: directory.appendingPathComponent("lazy-layout.json"))
        try check(store.iconPreviews.isEmpty, "读取设置时不应加载预览图标")
        let unavailable = directory.appendingPathComponent("Icons/rocket.png")
        let artwork = try Data(contentsOf: unavailable)
        try FileManager.default.removeItem(at: unavailable)
        let selected = try store.iconPreview(store.layout.iconStyle, appearance: .light)
        try check(Set(store.iconPreviews.keys) == ["classic"], "启动只加载当前图标，不依赖未选中的素材")
        try check(try store.iconPreview(.classic, appearance: .light) === selected, "同一图标应复用已有图片")
        let darkSelected = try store.iconPreview(.classic, appearance: .dark)
        try check(Set(store.iconPreviews.keys) == ["classic", "classic_dark"], "深色外观加载对应素材")
        try check(darkSelected !== selected, "经典图标深浅变体为不同素材")
        do {
            try store.prepareIconPreviews()
            throw LayoutError.invalid("缺失的预览素材必须明确报错")
        } catch IconArtworkError.missingArtwork(let path) {
            try check(path == unavailable.path, "错误应包含缺失素材路径")
        }
        try check(store.iconPreviews["rocket"] == nil, "加载失败不能缓存替代图片")
        try artwork.write(to: unavailable)
        try store.prepareIconPreviews()
        let expectedKeys = Set(IconStyle.allCases.flatMap { style in IconAppearance.allCases.map { style.assetName(for: $0) } })
        try check(Set(store.iconPreviews.keys) == expectedKeys, "打开设置时补齐全部图标")
        try check(store.iconPreviews["classic"] === selected && store.iconPreviews["classic_dark"] === darkSelected, "补齐预览时不重新读取当前图标")
        let previews = store.iconPreviews
        try store.prepareIconPreviews()
        try check(expectedKeys.allSatisfy { store.iconPreviews[$0] === previews[$0] }, "重复打开设置不重新加载预览")
        let rocketLight = try store.iconPreview(.rocket, appearance: .light)
        let rocketDark = try store.iconPreview(.rocket, appearance: .dark)
        try check(rocketLight === rocketDark, "火箭图标黑白共用同一张图片")
    }
}
