// 网格交互门控与上下文标识：以真实动画完成与递增 revision 判定几何何时允许响应指针输入。

import SwiftUI

/// 几何数据严格归属于唯一浏览上下文；模型切换到新页面后，此前渲染的旧页面不得再接收指针输入。
struct GridInteractionIdentity: Equatable {
    var page: Int
    var folder: String?
    var query: String
    var scrolling: Bool

    @MainActor init(store: Store) {
        page = store.page; folder = store.openFolder; query = store.query; scrolling = store.layout.scrolling
    }
    init(page: Int, folder: String? = nil, query: String = "", scrolling: Bool = false) {
        self.page = page; self.folder = folder; self.query = query; self.scrolling = scrolling
    }
    /// 判断两个上下文是否共享同一容器（文件夹、搜索词与滚动模式一致，仅页码可能不同）。
    func sharesContainer(with other: Self) -> Bool {
        folder == other.folder && query == other.query && scrolling == other.scrolling
    }
}

/// 由动画完成回调（而非固定耗时估算）放行已落定几何；通过单调版本号拒绝被新导航打断的过期完成事件。
@MainActor final class GridInteractionGate: ObservableObject {
    @Published private(set) var settledIdentity: GridInteractionIdentity?
    @Published private(set) var presentationReady = false
    @Published private(set) var containerReady = true
    private var containerRevision: UInt64 = 0
    private var pageRevision: UInt64 = 0
    private var presentationRevision: UInt64 = 0
    private var pageTarget: GridInteractionIdentity?
    private var presentationTarget = false

    func beginPage(_ identity: GridInteractionIdentity) -> UInt64 {
        pageRevision &+= 1; pageTarget = identity
        if settledIdentity != nil { settledIdentity = nil }
        return pageRevision
    }
    @discardableResult func completePage(_ revision: UInt64, identity: GridInteractionIdentity) -> Bool {
        guard revision == pageRevision, identity == pageTarget else { return false }
        if settledIdentity != identity { settledIdentity = identity }
        return true
    }
    func beginPresentation(_ visible: Bool) -> UInt64 {
        presentationRevision &+= 1; presentationTarget = visible
        if presentationReady { presentationReady = false }
        return presentationRevision
    }
    @discardableResult func completePresentation(_ revision: UInt64, visible: Bool) -> Bool {
        guard revision == presentationRevision, visible == presentationTarget else { return false }
        if presentationReady != visible { presentationReady = visible }
        return true
    }
    func beginContainer() -> UInt64 {
        containerRevision &+= 1
        containerReady = false
        return containerRevision
    }
    @discardableResult func completeContainer(_ revision: UInt64) -> Bool {
        guard revision == containerRevision else { return false }
        containerReady = true
        return true
    }
    /// 仅当窗口已展示、展示/容器动画均完成且已落定上下文与目标一致时允许网格交互。
    func permits(_ identity: GridInteractionIdentity, presented: Bool) -> Bool {
        presented && presentationReady && containerReady && settledIdentity == identity
    }
}
