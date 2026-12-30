// Dock 图标插件入口（NSDockTilePlugIn），运行在系统 Dock 进程中负责动态渲染应用图标。
// 通过 DistributedNotificationCenter 监听主应用的图标样式变更，并从 layout.json 读取最新配置。
import AppKit
import os

/// 实现 NSDockTilePlugIn，响应 Dock 生命周期与跨进程图标变更通知。
@objc(Back2LaunchpadDockTile)
@MainActor final class Back2LaunchpadDockTile: NSObject, @MainActor NSDockTilePlugIn {
    private var tile: NSDockTile?
    private var observer: NSObjectProtocol?
    private var appearanceObservation: NSKeyValueObservation?
    private let logger = Logger(subsystem: "local.back2launch.Back2Launchpad.DockTile", category: "appearance")
    func setDockTile(_ dockTile: NSDockTile?) {
        // Dock 卸载插件时会传入 nil，需清理旧观察者与视图以避免泄漏。
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil; appearanceObservation = nil; tile?.contentView = nil; tile = dockTile
        guard dockTile != nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(forName: IconStyle.changed,
            object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }
    private func refresh() {
        guard let tile else { return }
        do {
            let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Back2Launchpad/layout.json")
            let style = try IconStyle.read(from: url)
            let appearance = IconAppearance(resolving: NSApp.effectiveAppearance)
            let view = NSImageView(frame: NSRect(origin: .zero, size: tile.size))
            view.imageScaling = .scaleProportionallyUpOrDown
            view.image = try LauncherIcon.image(style, appearance: appearance)
            tile.contentView = view; tile.badgeLabel = nil; tile.display()
        } catch {
            // 读取或渲染失败时在角标显示 "!" 提示异常，避免静默回退。
            logger.error("Dock 图标更新失败：\(error.localizedDescription, privacy: .public)")
            tile.badgeLabel = "!"; tile.display()
        }
    }
}
