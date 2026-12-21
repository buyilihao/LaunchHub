import AppKit
import Combine
import SwiftUI

extension PagedInteractionChecks {
    @MainActor static func pageTailDrop(_ fixture: PagedInteractionFixture) throws {
        let store = fixture.store, paths = fixture.paths, window = fixture.window
        let beforeTailDrop = store.layout
        store.layout.pageStarts = [paths[4]]
        store.page = 1; fixture.settle()
        guard let owner = fixture.surface(window.contentView!), let sourceIcon = owner.config?.tiles[paths[4]]?.regions.first else {
            throw LayoutError.invalid("跨页拖动缺少来源图标")
        }
        try check(store.beginDrag(paths[4]), "在真实第二页开始拖动")
        owner.source = paths[4]; owner.sourceIdentity = GridInteractionIdentity(store: store)
        owner.origin = CGPoint(x: sourceIcon.midX, y: sourceIcon.midY); owner.moved = true
        // Use the real hover timer, page animation and geometry preferences.
        try check(owner.updateDestination(CGPoint(x: 1, y: sourceIcon.midY)), "悬停左边缘触发回到第一页")
        let pageDeadline = Date().addingTimeInterval(5)
        repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        while (store.page != 0 || owner.config?.permitsGridInteraction != true) && Date() < pageDeadline
        guard store.page == 0, let live = owner.config, live.permitsGridInteraction,
              let column = live.cells[paths[1]], let row = live.cells[paths[3]] else {
            throw LayoutError.invalid("跨页动画结束后第一页布局未就绪")
        }
        let emptySlot = CGPoint(x: column.midX, y: row.midY)
        try check(!live.cells.values.contains { $0.contains(emptySlot) }, "目标应是真实的末尾空槽")
        try check(owner.updateDestination(emptySlot) && store.dropIntent == .after(paths[3], nil), "真实页面末尾空槽应显示追加目标")
        owner.finishPointer(at: emptySlot, modifiers: []); fixture.settle()
        try check(store.error == nil && store.displayedPages[0] == Array(paths.prefix(5)) && store.dragging.isEmpty,
                  "实际悬停翻页后释放应成功移入第一页末尾")
        try check(try JSONDecoder().decode(Layout.self, from: Data(contentsOf: store.stateURL)) == store.layout,
                  "真实窗口跨页拖动应保存结果")
        store.layout = beforeTailDrop
    }
}
