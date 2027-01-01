import AppKit
import Combine
import QuartzCore
import SwiftUI

@main struct RenderEfficiencyChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        var mount = PageMountState(index: 2)
        try check(Array(mount.pages) == [2], "静止状态只挂载当前页")
        let outbound = mount.begin(index: 5, animated: true)
        try check(Array(mount.pages) == [2, 3, 4, 5], "跳页动画期间保留所有经过的页面")
        let reversed = mount.begin(index: 1, animated: true)
        try check(Array(mount.pages) == [1, 2, 3, 4, 5], "快速反向不能提前移除尚在画面中的旧页面")
        mount.complete(outbound, index: 5)
        try check(Array(mount.pages) == [1, 2, 3, 4, 5], "过时动画完成不能移除新动画的页面")
        mount.complete(reversed, index: 1)
        try check(Array(mount.pages) == [1], "最新动画结束后卸载离屏内容")
        _ = mount.begin(index: 9, animated: true)
        let immediate = mount.begin(index: 0, animated: false)
        try check(Array(mount.pages) == [0], "搜索或减少动态效果直接切换时无需保留过渡页")
        mount.complete(immediate, index: 0)

        var warmMount = PageMountState(index: 0)
        let warmRev = warmMount.begin(index: 1, animated: true)
        warmMount.complete(warmRev, index: 1, pageCount: 5, warmNeighbors: true)
        try check(Array(warmMount.pages) == [0, 1, 2], "空闲预热应保留当前页及左右相邻各一页")
        let nextWarm = warmMount.begin(index: 2, animated: true)
        try check(warmMount.pages.contains(2), "翻向预热页时第 0 帧已挂载目标页")
        warmMount.complete(nextWarm, index: 2, pageCount: 5, warmNeighbors: true)
        try check(Array(warmMount.pages) == [1, 2, 3], "翻页完成后滑动预热窗口并卸载远端页")
        let endWarm = warmMount.begin(index: 4, animated: true)
        warmMount.complete(endWarm, index: 4, pageCount: 5, warmNeighbors: true)
        try check(Array(warmMount.pages) == [3, 4], "末页预热不越界")

        let original = Folder(id: "folder", name: "工具", apps: ["a", "b"])
        var contents = original; contents.apps.reverse(); contents.pageStarts = ["a"]
        try check(FolderMenuState(folders: [original]) == FolderMenuState(folders: [contents]), "成员顺序和分页改变不能使目的菜单失效")
        contents.name = "开发工具"
        try check(FolderMenuState(folders: [original]) != FolderMenuState(folders: [contents]), "文件夹改名必须更新菜单")
        contents = original; contents.id = "replacement"
        try check(FolderMenuState(folders: [original]) != FolderMenuState(folders: [contents]), "同名不同文件夹必须更新菜单动作")
        try check(FolderMenuState(folders: [original]) != FolderMenuState(folders: []), "删除文件夹必须更新菜单")

        let visual = MarqueeVisualState()
        var updates = 0
        let observation = visual.objectWillChange.sink { updates += 1 }
        visual.update(nil)
        let rect = CGRect(x: 1, y: 2, width: 3, height: 4)
        visual.update(rect); visual.update(rect); visual.update(nil); visual.update(nil)
        try check(updates == 2 && visual.rect == nil, "框选重复坐标及重复清理不发布变化")
        withExtendedLifetime(observation) {}

        _ = NSApplication.shared
        var rootEvaluations = 0
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: MarqueeFixture(visual: visual) { rootEvaluations += 1 })
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let initialEvaluations = rootEvaluations
        for index in 1...10 {
            visual.update(CGRect(x: 0, y: 0, width: index, height: 20))
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        try check(initialEvaluations > 0 && rootEvaluations == initialEvaluations, "框选坐标只更新叠加层，不重新求值拥有它的根视图")

        let store = Store(stateURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("layout.json"))
        let folder = Folder(id: "folder", name: "文件夹", apps: ["child"])
        store.layout.folders = [folder]; store.layout.order = ["root-app", folder.id]
        store.apps = Dictionary(uniqueKeysWithValues: ["root-app", "child"].map { ($0, Application(id: $0, name: $0, icon: NSImage(), searchText: $0)) })
        let gate = GridInteractionGate()
        var rootMotion: Bool?
        window.contentView = NSHostingView(rootView: FolderVisibilityFixture(store: store, gate: gate) { snapshot, visible in
            if snapshot.folder == nil { rootMotion = visible }
        })
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try check(rootMotion == true, "根页显示时允许运行动画")
        store.activate(folder.id)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try check(rootMotion == false, "文件夹展开后透明根页停止动画")
        let unrelated = gate.beginContainer()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try check(rootMotion == false, "文件夹中的其他拖放动画不能重启透明根页动画")
        gate.completeContainer(unrelated)

        // While the folder stays open, paging or mutating folder state must not rebuild the frozen hidden root.
        var rootEvaluationsDuringFolder = 0
        let folderWithTwoPages = Folder(id: "folder", name: "文件夹", apps: ["child", "child2"])
        store.layout.columns = 1; store.layout.rows = 1
        store.layout.folders = [folderWithTwoPages]; store.layout.order = ["root-app", folderWithTwoPages.id]
        store.apps["child2"] = Application(id: "child2", name: "child2", icon: NSImage(), searchText: "child2")
        store.closeFolder()
        window.contentView = NSHostingView(rootView: FolderVisibilityFixture(store: store, gate: gate) { snapshot, visible in
            if snapshot.folder == nil {
                rootMotion = visible
                rootEvaluationsDuringFolder += 1
            }
        })
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        store.activate(folderWithTwoPages.id)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        try check(rootMotion == false, "文件夹展开后隐藏根页停止动画")
        let frozenRootCount = rootEvaluationsDuringFolder
        store.page = 1
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        store.page = 0
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try check(rootEvaluationsDuringFolder == frozenRootCount, "文件夹内翻页不得重新求值已冻结的隐藏根页")

        store.closeFolder()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        try check(rootMotion == true, "回到根页恢复动画")

        // Non-publishing hit geometry must not re-evaluate its hosting parent view.
        let hitGeometry = LauncherHitGeometry()
        var geometryHostEvaluations = 0
        window.contentView = NSHostingView(rootView: HitGeometryFixture(geometry: hitGeometry) { geometryHostEvaluations += 1 })
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let baselineGeometryEvaluations = geometryHostEvaluations
        let objA = NSObject()
        let objB = NSObject()
        let ownerA = ObjectIdentifier(objA)
        let ownerB = ObjectIdentifier(objB)
        hitGeometry.setActive(folder: false, scrolling: false, recordRootTiles: true)
        for step in 0..<20 {
            var geo = LayerMotionGeometry()
            geo.tiles = ["a": TileHitArea(bounds: CGRect(x: CGFloat(step), y: 10, width: 80, height: 100), iconSize: 80)]
            hitGeometry.updatePage(isFolder: false, owner: ownerA, geometry: geo)
            hitGeometry.updateComputedCells(isFolder: false, owner: ownerA, cells: ["a": CGRect(x: CGFloat(step), y: 10, width: 100, height: 120)])
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try check(geometryHostEvaluations == baselineGeometryEvaluations, "命中几何更新不得重新求值父视图")
        try check(hitGeometry.rootTiles["a"] != nil && hitGeometry.cells["a"]?.minX == 19, "命中几何保持最新坐标和根页缓存")
        hitGeometry.updatePage(isFolder: false, owner: ownerB, geometry: LayerMotionGeometry(tiles: ["b": TileHitArea(bounds: CGRect(x: 5, y: 5, width: 60, height: 80), iconSize: 60)]))
        hitGeometry.clearPage(isFolder: false, owner: ownerA)
        try check(hitGeometry.tiles["b"] != nil, "旧宿主卸载不能清空新宿主的命中几何")
        withExtendedLifetime((objA, objB)) {}
        hitGeometry.setActive(folder: true, scrolling: false, recordRootTiles: false)
        try check(hitGeometry.tiles.isEmpty && hitGeometry.rootTiles["b"] != nil, "切换到文件夹槽位立即隔离根页坐标并保留 rootTiles")

        // Transient rasterization on LayerMotionView (enabled during viewport motion, skipped for oversized strips).
        let motionView = LayerMotionView(frame: CGRect(x: 0, y: 0, width: 400, height: 240))
        window.contentView = motionView
        motionView.update(size: CGSize(width: 400, height: 240), state: LayerMotionState(), initial: nil, revision: 0, timing: nil, rasterizeDuringMotion: true) { _ in }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        var motionDone = false
        motionView.update(size: CGSize(width: 400, height: 240), state: LayerMotionState(transform: CGAffineTransform(translationX: -200, y: 0)), initial: nil, revision: 1, timing: .presentationHide, rasterizeDuringMotion: true) { _ in motionDone = true }
        try check(motionView.moving.layer?.shouldRasterize == true, "单视口动画期间应启用临时图层光栅化")
        RunLoop.main.run(until: Date().addingTimeInterval(0.28))
        try check(motionDone && motionView.moving.layer?.shouldRasterize == false, "动画完成后立即关闭临时光栅化")
        motionView.update(size: CGSize(width: 5000, height: 240), state: LayerMotionState(), initial: nil, revision: 2, timing: nil, rasterizeDuringMotion: true) { _ in }
        motionView.update(size: CGSize(width: 5000, height: 240), state: LayerMotionState(transform: CGAffineTransform(translationX: -1000, y: 0)), initial: nil, revision: 3, timing: .page, rasterizeDuringMotion: true) { _ in }
        try check(motionView.moving.layer?.shouldRasterize == false, "超宽多页长条不得触发超限纹理光栅化")
        motionView.cancel()

        // LayerMotionSync barrier commits paired animations together.
        let sync = LayerMotionSync()
        var committedOrder: [Int] = []
        sync.arm(revision: 42, participants: 2)
        sync.enqueue(revision: 42) { committedOrder.append(1) }
        try check(committedOrder.isEmpty, "第一个参与者到达时等待配对层完成布局")
        sync.enqueue(revision: 42) { committedOrder.append(2) }
        try check(committedOrder == [1, 2], "第二个参与者到达后在同一事务中同步提交")

        // GPU CABasicAnimation uninstall wiggle.
        let sampleCG = makeSolidCGImage(width: 64, height: 64, r: 220, g: 80, b: 60, a: 255)
        let sampleNS = NSImage(cgImage: sampleCG, size: NSSize(width: 64, height: 64))
        let wiggleApp = Application(id: "/Applications/Wiggle.app", name: "Wiggle", icon: sampleNS, searchText: "Wiggle")
        let wiggleView = WiggleIconLayerView(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        wiggleView.configure(app: wiggleApp, size: 80, phase: 0.5)
        window.contentView = wiggleView
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        guard let wiggleAnim = wiggleView.imageLayer.animation(forKey: "wiggle") as? CABasicAnimation else {
            throw LayoutError.invalid("卸载模式必须由 GPU CABasicAnimation 驱动抖动")
        }
        try check(wiggleAnim.keyPath == "transform.rotation.z" && wiggleAnim.autoreverses && wiggleAnim.repeatCount == .infinity,
                  "抖动动画应为无限往返旋转")
        window.contentView = nil
        try check(wiggleView.imageLayer.animation(forKey: "wiggle") == nil, "离屏后立即停止抖动动画")

        // Pre-decoded flat icon, 2x folder artwork, baked shadow cache (zero source retention) & opaque pre-blurred wallpaper.
        let decoded = AppArtwork.rasterized(sampleNS)
        let decodedCG = decoded.cgImage(forProposedRect: nil, context: nil, hints: nil)
        try check(decodedCG?.width == AppArtwork.decodedIconPixels && decodedCG?.height == AppArtwork.decodedIconPixels,
                  "应用图标应预解码为定尺寸平面位图")
        let folderImg = AppArtwork.folder(icons: [decoded])
        let folderCG = folderImg.cgImage(forProposedRect: nil, context: nil, hints: nil)
        try check(folderImg.size == NSSize(width: 100, height: 100) && folderCG?.width == 200 && folderCG?.height == 200,
                  "文件夹预览应为 2x Retina CGContext 位图")
        weak var weakSourceIcon: NSImage?
        var cachedShadow: NSImage?
        try autoreleasepool {
            let tempIcon = NSImage(cgImage: sampleCG, size: NSSize(width: 64, height: 64))
            weakSourceIcon = tempIcon
            let tempApp = Application(id: "/Applications/ShadowTest.app", name: "Shadow", icon: tempIcon, searchText: "Shadow")
            let firstShadow = AppArtwork.shadowedIcon(for: tempApp)
            let secondShadow = AppArtwork.shadowedIcon(for: tempApp)
            try check(firstShadow != nil && firstShadow === secondShadow, "烘焙阴影应命中缓存")
            var revisedApp = tempApp; revisedApp.iconRevision += 1
            let revisedShadow = AppArtwork.shadowedIcon(for: revisedApp)
            try check(revisedShadow != nil && revisedShadow !== firstShadow, "图标修订变化必须刷新烘焙阴影")
            cachedShadow = revisedShadow
        }
        try check(weakSourceIcon == nil && cachedShadow != nil, "烘焙阴影缓存不得强持有原始应用图标")

        try check(WallpaperBlurRenderer.blurRadius(forDimming: 0) == 0 && WallpaperBlurRenderer.blurRadius(forDimming: 0.25) == 14
                  && WallpaperBlurRenderer.blurRadius(forDimming: 0.5) == 28 && WallpaperBlurRenderer.blurRadius(forDimming: 0.9) == 28,
                  "背景深度应线性驱动模糊强度并钳制越界值")
        try check(WallpaperBlurRenderer.folderBlurRadius(forBase: 16) == 28 && WallpaperBlurRenderer.folderBlurRadius(forBase: 0) == 12
                  && WallpaperBlurRenderer.folderBlurRadius(forBase: 28) == 40,
                  "文件夹面板内模糊必须严格略强于常规背景")
        let wallCG = makeSolidCGImage(width: 2048, height: 1152, r: 40, g: 120, b: 200, a: 255)
        guard let blurredWall = WallpaperBlurRenderer.render(cgImage: wallCG, targetSize: CGSize(width: 1920, height: 1080)),
              let blurredCG = blurredWall.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw LayoutError.invalid("预模糊壁纸渲染失败")
        }
        try check(blurredCG.width <= 1280 && blurredCG.height <= 1280, "预模糊壁纸应下采样避免保存 4K/6K 大纹理")
        try check(cornerAlpha(blurredCG) == 255, "预模糊壁纸经 CIAffineClamp 后四角必须完全不透明")

        print("PASS: transition page mounting, neighbor pre-warming, interrupted jumps, exact folder menu dependencies, marquee & hit-geometry host isolation, frozen hidden root, transient rasterization, sync barrier, GPU wiggle, pre-decoded artwork/shadows, blur-depth mapping and opaque pre-blurred wallpaper")
    }

    private static func makeSolidCGImage(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            pixels[index] = r; pixels[index + 1] = g; pixels[index + 2] = b; pixels[index + 3] = a
        }
        let ctx = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return ctx.makeImage()!
    }

    private static func cornerAlpha(_ image: CGImage) -> UInt8 {
        var pixel: [UInt8] = [0, 0, 0, 0]
        let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixel[3]
    }
}

private struct HitGeometryFixture: View {
    let geometry: LauncherHitGeometry
    let evaluated: () -> Void
    var body: some View {
        let _ = evaluated()
        Color.clear
    }
}

private struct MarqueeFixture: View {
    @State var visual: MarqueeVisualState
    let evaluated: () -> Void
    var body: some View {
        let _ = evaluated()
        ZStack { Color.clear; MarqueeOverlay(visual: visual) }
    }
}

private struct FolderVisibilityFixture: View {
    @ObservedObject var store: Store
    let gate: GridInteractionGate
    let evaluated: (GridPresentation, Bool) -> Void
    var body: some View {
        FolderMotion(target: GridPresentation(store: store), sourceFrames: [:], animate: false, gate: gate, collapsedTransform: { _, _, _ in .identity }) { snapshot, _, motionVisible in
            let _ = evaluated(snapshot, motionVisible)
            Color.clear
        }
    }
}
