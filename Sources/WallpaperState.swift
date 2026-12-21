// 壁纸状态与可见性驱动的延迟加载缓存：避免启动台隐藏时频繁访问系统壁纸服务。
// 泛型化 Screen 参数以解耦 AppKit 类型，便于单元测试验证脏标记与延迟刷新逻辑。

import AppKit
import Combine

/// 描述当前目标屏幕与展示状态的壁纸上下文快照。
struct WallpaperContext<Screen: Equatable>: Equatable {
    let screen: Screen
    let presented: Bool
}

/// 查询桌面壁纸 URL 本身会访问系统服务；隐藏状态下的变更仅标记缓存失效，
/// 待展示更新时一次性解析最新屏幕与 Space 对应的壁纸。
@MainActor final class WallpaperState<Screen: Equatable>: ObservableObject {
    @Published private(set) var image: NSImage?
    private var context: WallpaperContext<Screen>?
    private var url: URL?
    private var dirty = true
    private let resolve: (Screen) -> URL?
    private let load: (URL) -> NSImage?

    init(resolve: @escaping (Screen) -> URL?, load: @escaping (URL) -> NSImage? = { NSImage(contentsOf: $0) }) {
        self.resolve = resolve; self.load = load
    }

    func update(_ context: WallpaperContext<Screen>) {
        if self.context?.screen != context.screen || (context.presented && self.context?.presented != true) {
            dirty = true
        }
        self.context = context
        refreshIfVisible()
    }

    func invalidate(_ context: WallpaperContext<Screen>? = nil) {
        if let context { self.context = context }
        dirty = true
        refreshIfVisible()
    }

    private func refreshIfVisible() {
        guard dirty, let context, context.presented else { return }
        dirty = false
        let current = resolve(context.screen)
        guard current != url else { return }
        url = current
        image = current.flatMap(load)
    }
}
