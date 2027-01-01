import AppKit
import QuartzCore
import SwiftUI

extension PagedInteractionChecks {
    @MainActor static func folderReopenOrigin(_ fixture: PagedInteractionFixture) throws {
        let store = fixture.store, paths = fixture.paths, window = fixture.window
        let original = store.layout
        let top = Folder(id: "reopen-top", name: "上方文件夹", apps: [paths[0]])
        let bottom = Folder(id: "reopen-bottom", name: "下方文件夹", apps: [paths[1]])
        var layout = original
        layout.columns = 3; layout.rows = 2; layout.scrolling = false; layout.sort = "custom"
        layout.folders = [top, bottom]
        layout.order = [top.id, paths[2], paths[3], paths[4], bottom.id, paths[5]]
        defer {
            store.openFolder = nil
            store.layout = original
            store.page = 0
            fixture.settle()
        }
        store.openFolder = nil
        store.query = ""
        store.layout = layout
        store.page = 0
        fixture.settle()
        guard let owner = fixture.surface(window.contentView!), let config = owner.config,
              let topSource = config.tiles[top.id]?.regions.first,
              let bottomSource = config.tiles[bottom.id]?.regions.first else {
            throw LayoutError.invalid("缺少上下文件夹起点测试布局")
        }
        try check(bottomSource.midY - topSource.midY > 80, "测试布局必须让两个文件夹分别位于屏幕上下部")
        store.activate(top.id); fixture.settle()
        store.closeFolder(); fixture.settle()
        store.activate(bottom.id)
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        func openAnimations(_ view: NSView) -> [CAAnimationGroup] {
            var own: [CAAnimationGroup] = []
            if let motion = view as? LayerMotionView,
               let group = motion.moving.layer?.animation(forKey: "navigation") as? CAAnimationGroup {
                own.append(group)
            }
            return own + view.subviews.flatMap(openAnimations)
        }
        let groups = openAnimations(window.contentView!).filter { abs($0.duration - LayerMotionTiming.folderOpen.duration) < 0.001 }
        let size = window.contentView!.bounds.size
        let panel = FolderPanelGeometry.layout(size: size, pageCounts: [1], columns: store.layout.columns,
                                               rows: store.layout.rows, iconSize: store.iconSize)
        let collapsed = FolderPanelTransform.transform(progress: 0, source: bottomSource, destination: panel.bounds, size: size)
        let starts = groups.compactMap { ($0.animations?.first as? CABasicAnimation)?.fromValue as? NSValue }
        try check(starts.contains { abs($0.pointValue.x - collapsed.tx) < 0.001 && abs($0.pointValue.y - collapsed.ty) < 0.001 },
                  "打开屏幕下部文件夹时，文件夹面板必须从下部图标位置展开，而不是沿用上一个文件夹的起点")
        fixture.settle()
        try check(store.openFolder == bottom.id, "测试结束前下方文件夹已展开")
        store.closeFolder(); fixture.settle()
        print("PASS: retained hidden folder layer reopens from the newly activated folder icon position")
    }
}
