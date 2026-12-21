import AppKit

extension PagedInteractionChecks {
    @MainActor static func emptySearchLayout(_ fixture: PagedInteractionFixture) throws {
        let store = fixture.store
        fixture.settle()
        defer { store.query = ""; store.layout.fullscreen = false; store.layout.scrolling = false }
        for fullscreen in [false, true] {
            store.layout.fullscreen = fullscreen
            for scrolling in [false, true] {
                store.layout.scrolling = scrolling
                let target = fixture.paths[11]
                store.query = "PageFixture11"
                try check(store.currentItems == [target], "隐藏前应有唯一匹配项")
                for hidden in [false, true] {
                    if hidden {
                        try check(store.hideApplications([target]), "保存隐藏状态失败")
                        try check(store.query == "PageFixture11" && store.currentItems.isEmpty, "隐藏后应保留搜索词并清空结果")
                    }
                    fixture.settle()
                    let content = fixture.window.contentView!
                    let viewport = fixture.window.convertToScreen(content.convert(content.bounds, to: nil))
                    guard let owner = fixture.surface(content),
                          let header = owner.config?.controlFrames.first(where: { abs($0.width - 290) < 1 }) else {
                        throw LayoutError.invalid("缺少搜索框位置")
                    }
                    try check(abs(header.midX - owner.bounds.midX) < 1, "搜索框应水平居中：\(header)")
                    if store.currentItems.isEmpty {
                        let nodes = fixture.elements(fixture.window.contentView!)
                        let message = nodes.first { node in
                            node.accessibilityLabel?() == "没有匹配的应用" ||
                                (node as? NSObject)?.value(forKey: "accessibilityValue") as? String == "没有匹配的应用"
                        }
                        guard let rect = message?.accessibilityFrame?(), !rect.isEmpty else {
                            throw LayoutError.invalid("空搜索结果应显示提示")
                        }
                        try check(viewport.contains(rect) && abs(viewport.midX - rect.midX) < 1, "空状态提示应在窗口内水平居中：\(rect)")
                    }
                }
                try check(store.unhideApplication(target), "恢复测试应用失败")
            }
        }
        print("PASS: centered search bar and visible empty state in paged and scrolling layouts")
    }
}
