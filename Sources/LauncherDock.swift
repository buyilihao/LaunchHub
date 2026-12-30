// 程序坞独立隐藏控制器：通过 PresentationOptions 的 .hideDock 控制系统程序坞显隐。
// 仅切换 hideDock 位并保留其余展示选项，启动台收起、失活或退出时恢复程序坞。

import AppKit

/// 管理全屏启动台展示期间的程序坞隐藏状态；读写下发方式可注入以便独立测试。
@MainActor final class LauncherDock {
    private let options: () -> NSApplication.PresentationOptions
    private let apply: (NSApplication.PresentationOptions) -> Void
    private(set) var hidden = false

    init(options: (() -> NSApplication.PresentationOptions)? = nil,
         apply: ((NSApplication.PresentationOptions) -> Void)? = nil) {
        self.options = options ?? { NSApplication.shared.presentationOptions }
        self.apply = apply ?? { NSApplication.shared.presentationOptions = $0 }
    }

    /// 切换程序坞隐藏状态；force 为 true 时忽略本地状态缓存强制重新下发。
    func setHidden(_ hidden: Bool, force: Bool = false) {
        guard force || self.hidden != hidden else { return }
        var next = options()
        if hidden { next.insert(.hideDock) } else { next.remove(.hideDock) }
        apply(next)
        self.hidden = hidden
    }
}
