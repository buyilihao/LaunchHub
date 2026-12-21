// 应用启动执行器：封装 NSWorkspace 异步打开应用包逻辑，并将结果回调统一派发回 MainActor。
import AppKit

/// 通过 NSWorkspace 启动并前置激活应用；若系统未报错但也未返回应用实例，则构造显式失败错误。
@MainActor enum ApplicationLaunching {
    typealias Completion = @MainActor (Error?) -> Void
    typealias Open = @MainActor (URL, @escaping Completion) -> Void

    static func open(_ url: URL, completion: @escaping Completion) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.hides = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { application, error in
            let failure = error ?? (application == nil ? NSError(domain: "Back2Launchpad.ApplicationLaunching", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "系统未返回已启动的应用：\(url.path)"]) : nil)
            Task { @MainActor in completion(failure) }
        }
    }
}
