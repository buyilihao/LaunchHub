// 菜单栏独立隐藏控制器：通过动态解析 SkyLight 私有符号调整菜单栏透明度。
// 避免使用会连带隐藏 Dock 的 PresentationOptions，并在系统 ABI 不兼容时显式报错。

import AppKit
import Darwin

/// 仅隐藏菜单栏画面：AppKit 的 PresentationOptions 会将隐藏菜单栏与隐藏 Dock 绑定，
/// 与保持 Dock 可用的启动台不兼容。此处显式动态解析 SkyLight 私有 ABI，不可用时明确上报错误。
@MainActor final class LauncherMenuBar {
    private typealias Connection = @convention(c) () -> Int32
    private typealias SetAlpha = @convention(c) (Int32, Double, Double, Float) -> Int32
    private var library: UnsafeMutableRawPointer?
    private var apply: ((Float) throws -> Void)?
    private(set) var hidden = false

    init(apply: ((Float) throws -> Void)? = nil) { self.apply = apply }

    /// 切换菜单栏隐藏状态；按需延迟加载 SkyLight 符号，force 为 true 时忽略本地状态缓存强制下发。
    func setHidden(_ hidden: Bool, force: Bool = false) throws {
        guard force || self.hidden != hidden else { return }
        if apply == nil { try loadAPI() }
        guard let apply else { throw LayoutError.invalid("菜单栏控制接口未初始化") }
        try apply(hidden ? 0 : 1)
        self.hidden = hidden
    }

    private func loadAPI() throws {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL) else {
            throw LayoutError.invalid("无法加载菜单栏控制接口：\(String(cString: dlerror()))")
        }
        guard let connectionSymbol = dlsym(library, "CGSMainConnectionID"),
              let alphaSymbol = dlsym(library, "CGSSetMenuBarInsetAndAlpha") else {
            dlclose(library)
            throw LayoutError.invalid("当前 macOS 不支持独立隐藏菜单栏；Dock 显示设置未修改")
        }
        let connection = unsafeBitCast(connectionSymbol, to: Connection.self)
        let setAlpha = unsafeBitCast(alphaSymbol, to: SetAlpha.self)
        self.library = library
        apply = { alpha in
            let result = setAlpha(connection(), 0, 1, alpha)
            guard result == CGError.success.rawValue else {
                throw LayoutError.invalid("菜单栏显示状态更新失败（WindowServer：\(result)）")
            }
        }
    }

    deinit { if let library { dlclose(library) } }
}
