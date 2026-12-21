// 应用启动入口：手动初始化 NSApplication 与 AppDelegate 并运行主事件循环。
// 使用 withExtendedLifetime 持有 delegate，避免 NSApplication.delegate 弱引用提前释放。
import AppKit

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
