import AppKit
import Combine

@main struct WallpaperChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw NSError(domain: "WallpaperChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        let firstURL = URL(fileURLWithPath: "/wallpaper/first.png")
        let secondURL = URL(fileURLWithPath: "/wallpaper/second.png")
        let firstImage = NSImage(size: CGSize(width: 3840, height: 2160))
        let secondImage = NSImage(size: CGSize(width: 5120, height: 2880))
        var desktop: URL? = firstURL
        var reads: [Int] = []
        var loads: [URL] = []
        let state = WallpaperState<Int>(resolve: { screen in reads.append(screen); return desktop }, load: { url in
            loads.append(url); return url == firstURL ? firstImage : secondImage
        })
        var publications = 0
        let observation = state.objectWillChange.sink { publications += 1 }
        state.update(WallpaperContext(screen: 1, presented: false))
        state.invalidate()
        state.update(WallpaperContext(screen: 2, presented: false))
        state.invalidate()
        try check(reads.isEmpty && loads.isEmpty && publications == 0, "隐藏时屏幕及Space变化不查询桌面，不加载图片或发布图像")
        // launcherShown arrives before this visibility change; it no longer
        // performs a wallpaper lookup. The combined context resolves screen 2.
        state.update(WallpaperContext(screen: 2, presented: true))
        state.update(WallpaperContext(screen: 2, presented: true))
        try check(reads == [2] && loads == [firstURL] && state.image === firstImage && publications == 1,
                  "首次显示只查询一次最终屏幕，重复更新不查询或解码")
        state.invalidate()
        try check(reads == [2, 2] && loads == [firstURL] && publications == 1,
                  "可见Space变化立即查询，URL不变复用原图")
        desktop = secondURL
        state.invalidate()
        try check(reads == [2, 2, 2] && loads == [firstURL, secondURL] && state.image === secondImage,
                  "可见壁纸变化立即加载原始画质图像")
        state.invalidate(WallpaperContext(screen: 3, presented: false))
        try check(reads.count == 3 && loads.count == 2, "Space通知携带最新隐藏状态时，不依赖下一次视图求值也能停止读取")
        state.update(WallpaperContext(screen: 3, presented: false))
        desktop = firstURL
        state.invalidate(); state.invalidate()
        try check(reads.count == 3 && loads.count == 2 && state.image === secondImage,
                  "再次隐藏保留现有图像，但不读取新的壁纸")
        state.update(WallpaperContext(screen: 4, presented: true))
        try check(reads == [2, 2, 2, 4] && loads == [firstURL, secondURL, firstURL],
                  "屏幕与显示状态同时变化只读取最新屏幕一次")
        state.update(WallpaperContext(screen: 4, presented: false))
        state.update(WallpaperContext(screen: 4, presented: true))
        try check(reads.count == 5 && loads.count == 3, "再次显示会检查未发Space通知的壁纸更新，但相同URL不重载")
        desktop = nil
        state.invalidate()
        try check(state.image == nil && loads.count == 3, "系统不再提供壁纸时清除旧图，不发明备用图像")
        withExtendedLifetime(observation) {}
        print("PASS: hidden wallpaper zero reads/loads, coalesced presentation and screen updates, immediate visible Space updates, unchanged-image reuse and original-resolution image identity")
    }
}
