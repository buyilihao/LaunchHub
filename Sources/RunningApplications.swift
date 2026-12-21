// 运行中应用追踪器：订阅 NSWorkspace 启停通知并维护路径索引，驱动启动台运行态指示圆点。
// 窗口隐藏期间延迟发布变更通知，避免后台应用启停触发不必要的 SwiftUI 重绘。
import AppKit
import Combine

/// 为存在多开实例的应用按启动顺序维护索引；按路径查询仅读取内存字典，绝不在此路径拉取进程元数据。
struct RunningApplicationIndex<Identity: Hashable, Application> {
    private struct Entry {
        let identity: Identity
        let application: Application
    }
    private var applicationsByPath: [String: [Entry]] = [:]
    private var pathByIdentity: [Identity: String] = [:]

    func application(at path: String) -> Application? { applicationsByPath[path]?.first?.application }

    @discardableResult mutating func insert(_ application: Application, identity: Identity, at path: String) -> Bool {
        if let previous = pathByIdentity[identity] {
            if previous == path { return false }
            remove(identity)
        }
        applicationsByPath[path, default: []].append(Entry(identity: identity, application: application))
        pathByIdentity[identity] = path
        return true
    }

    @discardableResult mutating func remove(_ identity: Identity) -> Bool {
        guard let path = pathByIdentity.removeValue(forKey: identity) else { return false }
        applicationsByPath[path]?.removeAll { $0.identity == identity }
        if applicationsByPath[path]?.isEmpty == true { applicationsByPath.removeValue(forKey: path) }
        return true
    }
}

/// 运行应用追踪过程中的异常（通知缺少应用实例或程序包 URL 非本地文件路径）。
enum RunningApplicationsFailure: LocalizedError, Equatable {
    case missingApplication(notification: String)
    case invalidBundleURL(String)

    var errorDescription: String? {
        switch self {
        case .missingApplication(let name): return "运行应用状态通知缺少有效的 NSRunningApplication：\(name)"
        case .invalidBundleURL(let value): return "运行应用的程序包 URL 不是有效的本地路径：\(value)"
        }
    }
}

/// 独立于 Actor 隔离持有通知观察者令牌，确保对象销毁时始终能安全从 NotificationCenter 注销。
private final class RunningApplicationObservations {
    let center: NotificationCenter
    var tokens: [NSObjectProtocol] = []
    init(center: NotificationCenter) { self.center = center }
    deinit { tokens.forEach(center.removeObserver) }
}

/// 在主线程维护运行中应用的路径索引，并按启动台可见状态节流 UI 变更发布。
@MainActor final class RunningApplications: ObservableObject {
    @Published private(set) var failure: RunningApplicationsFailure?
    // NSRunningApplication 的相等性标识单个应用生命周期；SDK 明确要求不要比较 processIdentifier（可能为 -1 或变化）。
    private var index = RunningApplicationIndex<NSRunningApplication, NSRunningApplication>()
    private let observations: RunningApplicationObservations
    private let applicationPath: (NSRunningApplication) -> Result<String?, RunningApplicationsFailure>
    private var presented: Bool
    private var pendingPublication = false

    convenience init(workspace: NSWorkspace = .shared, presented: Bool = true) {
        self.init(notificationCenter: workspace.notificationCenter, presented: presented, snapshot: { workspace.runningApplications })
    }

    /// 依赖注入构造器，便于独立测试生命周期逻辑而不依赖宿主当前运行的应用。
    init(notificationCenter: NotificationCenter, presented: Bool = true,
         applicationPath: ((NSRunningApplication) -> Result<String?, RunningApplicationsFailure>)? = nil,
         snapshot: () -> [NSRunningApplication]) {
        self.presented = presented
        self.applicationPath = applicationPath ?? Self.bundlePath
        observations = RunningApplicationObservations(center: notificationCenter)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let token = notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated { self?.receive(notification) }
            }
            observations.tokens.append(token)
        }
        // 先注册观察者再读取初始快照：读取期间发生的启停由通知补齐，无需二次枚举。
        for application in snapshot() {
            switch self.applicationPath(application) {
            case .success(let path): if let path { index.insert(application, identity: application, at: path) }
            case .failure(let error): failure = error
            }
        }
    }

    func application(at path: String) -> NSRunningApplication? { index.application(at: path) }

    /// 更新启动台可见状态；从隐藏切回显示时一次性补发隐藏期间积压的变更通知。
    func setPresented(_ presented: Bool) {
        guard self.presented != presented else { return }
        self.presented = presented
        if presented && pendingPublication {
            pendingPublication = false
            objectWillChange.send()
        }
    }

    private static func bundlePath(of application: NSRunningApplication) -> Result<String?, RunningApplicationsFailure> {
        guard !application.isTerminated, let url = application.bundleURL else { return .success(nil) }
        guard url.isFileURL, !url.path.isEmpty else { return .failure(.invalidBundleURL(url.absoluteString)) }
        return .success(url.path)
    }

    private func receive(_ notification: Notification) {
        guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            failure = .missingApplication(notification: notification.name.rawValue)
            return
        }
        var candidate = index
        let changed: Bool
        if notification.name == NSWorkspace.didTerminateApplicationNotification {
            changed = candidate.remove(application)
        } else {
            switch applicationPath(application) {
            case .success(let path):
                // 无程序包的系统进程无法对应应用磁贴；通知送达前已退出的应用也不再进入索引。
                guard let path else { return }
                changed = candidate.insert(application, identity: application, at: path)
            case .failure(let error): failure = error; return
            }
        }
        if changed {
            if presented { objectWillChange.send() } else { pendingPublication = true }
            index = candidate
        }
    }
}
