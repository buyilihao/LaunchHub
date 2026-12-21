import AppKit

@main struct GenerateIcon {
    @MainActor static func main() throws {
        guard CommandLine.arguments.count == 2 else { throw IconArtworkError.encoding }
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let runtime = directory.deletingLastPathComponent().appendingPathComponent("RenderedIcons")
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
        for style in IconStyle.allCases {
            let bitmap = try LauncherIconRenderer.bitmap(style, pixels: 512)
            let data = try LauncherIconRenderer.png(bitmap)
            try data.write(to: runtime.appendingPathComponent("\(style.rawValue).png"), options: .atomic)
        }
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let bitmap = try LauncherIconRenderer.bitmap(.classic, pixels: size * scale)
                let data = try LauncherIconRenderer.png(bitmap)
                let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
                try data.write(to: directory.appendingPathComponent(name), options: .atomic)
            }
        }
    }
}
