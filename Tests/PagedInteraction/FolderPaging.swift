import AppKit
import Combine
import QuartzCore
import SwiftUI

extension PagedInteractionChecks {
    @MainActor static func folderPaging(_ fixture: PagedInteractionFixture) throws {
        let store = fixture.store, paths = fixture.paths
        let folder = Folder(name: "分页测试", apps: Array(paths.prefix(12)))
        store.layout.folders = [folder]
        store.layout.order = [folder.id] + Array(paths.suffix(6))
        fixture.settle()
        func timings(_ view: NSView) -> [TimeInterval] {
            let own = (view as? LayerMotionView)?.moving.layer?.animation(forKey: "navigation").map { [$0.duration] } ?? []
            return own + view.subviews.flatMap(timings)
        }
        store.activate(folder.id)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try check(timings(fixture.window.contentView!).contains(0.36), "真实文件夹展开必须使用收紧时长的 Core Animation")
        fixture.settle()
        for page in [0, 1, 0] { try fixture.verifyPage(page) }
        store.closeFolder()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        try check(timings(fixture.window.contentView!).contains(0.24), "真实文件夹收起必须使用利落时长的 Core Animation")
        fixture.settle()
        try fixture.verifyPage(store.page)
        // Reverse folder animation before either endpoint has settled.
        for _ in 0..<2 {
            store.activate(folder.id)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            store.closeFolder()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        fixture.settle()
        try check(store.openFolder == nil, "连续开合后保留最后的收起状态")
        try fixture.verifyPage(store.page)
        store.activate(folder.id); fixture.settle()
        try fixture.verifyPage(1)
        try check(store.uninstallRequest == nil, "验证不能发起真实卸载")
    }
}
