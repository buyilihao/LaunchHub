import AppKit
import Combine

extension PagedInteractionChecks {
    @MainActor static func hidePreservesPage(_ fixture: PagedInteractionFixture) throws {
        let store = fixture.store, paths = fixture.paths, window = fixture.window
        let original = store.layout
        defer { store.layout = original; store.selection = []; store.page = 0; fixture.settle() }

        func verifyCurrentPageInPlace(_ expectedPage: Int, context: String) throws {
            try check(store.page == expectedPage, "\(context)：应停留在第 \(expectedPage + 1) 页，实际为第 \(store.page + 1) 页")
            guard let owner = fixture.surface(window.contentView!), let config = owner.config else {
                throw LayoutError.invalid("\(context)：缺少网格交互视图")
            }
            try check(config.permitsGridInteraction, "\(context)：隐藏后当前页应保持可交互")
            try check(Set(config.tiles.keys) == Set(store.currentItems), "\(context)：点击区域应精确反映当前页剩余应用")
            for id in store.currentItems {
                guard let icon = config.tiles[id]?.regions.first else { throw LayoutError.invalid("\(context)：缺少图标区域 \(id)") }
                let screenIcon = window.convertToScreen(owner.convert(icon, to: nil))
                let native = try fixture.frame(label: store.name(id))
                try check(native.contains(CGPoint(x: screenIcon.midX, y: screenIcon.midY)),
                          "\(context)：\(store.name(id)) 原生命中区域应位于重排后的当前页位置")
                for host in fixture.motionHosts(window.contentView!) where fixture.elements(host).contains(where: { $0.accessibilityLabel?() == store.name(id) }) {
                    let point = host.convert(window.convertPoint(fromScreen: CGPoint(x: screenIcon.midX, y: screenIcon.midY)), from: nil)
                    try check(host.bounds.contains(point), "\(context)：当前页图标必须仍在可绘制范围内")
                }
            }
        }

        try fixture.verifyPage(1)
        var pageChanges = 0
        let observation = store.$page.dropFirst().sink { _ in pageChanges += 1 }
        defer { observation.cancel() }

        // Single-app hide on page 2 refreshes page 2 in place without jumping to page 1.
        try check(store.hideApplications([paths[8]]), "第二页隐藏单个应用失败")
        fixture.settle()
        try check(pageChanges == 0 && store.currentItems == [paths[6], paths[7], paths[9], paths[10], paths[11], paths[12]],
                  "第二页隐藏单个应用不得触发回首页翻页")
        try verifyCurrentPageInPlace(1, context: "第二页单个隐藏")

        // Multi-selection hide on page 2 refreshes page 2 in place and clears selection.
        store.selection = [paths[9], paths[10]]
        fixture.settle()
        try check(store.hideApplications(store.selection), "第二页批量隐藏失败")
        fixture.settle()
        try check(pageChanges == 0 && store.selection.isEmpty && store.displayedPages.count == 3,
                  "第二页批量隐藏应停留在第二页并退出多选")
        try verifyCurrentPageInPlace(1, context: "第二页批量隐藏")

        // Shrinking total pages from 3 to 2 while on page 2 stays on page 2 with resized strip.
        try check(store.hideApplications([paths[11], paths[12], paths[13]]), "缩减页数时隐藏失败")
        fixture.settle()
        try check(pageChanges == 0 && store.displayedPages.count == 2 && store.currentItems == [paths[6], paths[7], paths[14], paths[15], paths[16], paths[17]],
                  "总页数由 3 减为 2 时仍应停留在第二页")
        try verifyCurrentPageInPlace(1, context: "缩减总页数后仍在第二页")

        // Unhiding from settings while viewing page 2 also stays on page 2.
        try check(store.unhideApplication(paths[8]), "取消隐藏失败")
        fixture.settle()
        try check(pageChanges == 0 && store.displayedPages.count == 3, "取消隐藏不应跳回第一页")
        try verifyCurrentPageInPlace(1, context: "取消隐藏保持第二页")

        // Hiding every remaining app on the last page clamps cleanly to the previous page.
        try check(store.hideApplications(Array(paths[6..<18])), "隐藏末页所有剩余应用失败")
        fixture.settle()
        try check(store.displayedPages.count == 1, "剩余内容应只剩第一页")
        try verifyCurrentPageInPlace(0, context: "末页清空后夹取到第一页")

        print("PASS: hiding and unhiding on page 2 refresh in place without returning to page 1, including strip resize and last-page clamping")
    }
}
