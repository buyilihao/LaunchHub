import AppKit
import Combine

private final class TrackingNotificationCenter: NotificationCenter, @unchecked Sendable {
    private(set) var activeObservers: Set<ObjectIdentifier> = []
    private(set) var removedObservers = 0
    override func addObserver(forName name: NSNotification.Name?, object obj: Any?, queue: OperationQueue?, using block: @escaping @Sendable (Notification) -> Void) -> NSObjectProtocol {
        let token = super.addObserver(forName: name, object: obj, queue: queue, using: block)
        activeObservers.insert(ObjectIdentifier(token as AnyObject))
        return token
    }
    override func removeObserver(_ observer: Any) {
        if activeObservers.remove(ObjectIdentifier(observer as AnyObject)) != nil { removedObservers += 1 }
        super.removeObserver(observer)
    }
}

@main struct RunningApplicationChecks {
    private struct Lifetime: Hashable { let pid: Int; let generation: Int }
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw NSError(domain: "RunningApplicationChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        let first = Lifetime(pid: 100, generation: 1)
        let second = Lifetime(pid: 101, generation: 1)
        let reusedPID = Lifetime(pid: 100, generation: 2)
        var index = RunningApplicationIndex<Lifetime, String>()
        let path = "/Applications/Fixture.app"
        try check(index.application(at: path) == nil, "未运行的应用没有索引项")
        try check(index.insert("first", identity: first, at: path), "首次启动进入索引")
        try check(index.insert("second", identity: second, at: path), "第二实例进入同一路径")
        try check(index.application(at: path) == "first", "多实例维持最先仍运行的实例")
        try check(!index.insert("duplicate", identity: first, at: path), "重复启动通知不能重复插入")
        try check(index.application(at: path) == "first", "重复通知保留已有实例顺序")
        try check(index.remove(first) && index.application(at: path) == "second", "首实例退出后保留第二实例")
        try check(!index.remove(first) && index.application(at: path) == "second", "重复退出通知不能删除其他实例")
        try check(index.insert("reused PID", identity: reusedPID, at: path), "重用PID的新生命周期独立进入索引")
        try check(!index.remove(first), "迟到的旧实例退出不能删除重用PID的新实例")
        try check(index.remove(second) && index.application(at: path) == "reused PID", "其他实例退出后仍保留重用PID的新实例")
        let movedPath = "/Applications/MovedFixture.app"
        try check(index.insert("moved", identity: reusedPID, at: movedPath), "同一实例程序包位置变化会更新路径")
        try check(index.application(at: path) == nil && index.application(at: movedPath) == "moved", "旧路径不能残留实例")
        try check(index.remove(reusedPID) && index.application(at: movedPath) == nil, "最后一实例退出后删除路径")

        let center = TrackingNotificationCenter()
        var snapshots = 0
        var observedBeforeSnapshot = false
        var registry: RunningApplications? = RunningApplications(notificationCenter: center, snapshot: {
            snapshots += 1
            observedBeforeSnapshot = center.activeObservers.count == 2
            return []
        })
        weak var weakRegistry = registry
        try check(observedBeforeSnapshot && snapshots == 1, "先订阅启动/退出，再读取唯一初始快照")
        for _ in 0..<100 { try check(registry!.application(at: path) == nil, "空快照查询为未运行") }
        try check(snapshots == 1 && registry!.failure == nil, "查询不能重新获取系统快照")
        center.post(name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        try check(registry!.failure == .missingApplication(notification: NSWorkspace.didLaunchApplicationNotification.rawValue), "缺少应用的通知必须公开失败")
        center.post(name: NSWorkspace.didTerminateApplicationNotification, object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: "wrong type"])
        try check(registry!.failure == .missingApplication(notification: NSWorkspace.didTerminateApplicationNotification.rawValue), "错误类型的通知也必须公开失败")
        registry = nil
        try check(weakRegistry == nil, "观察回调不能强引用状态对象")
        try check(center.activeObservers.isEmpty && center.removedObservers == 2, "对象销毁时必须注销两个观察者")
        center.post(name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        try check(center.activeObservers.isEmpty, "销毁后不能重新注册观察者")

        let hiddenCenter = NotificationCenter()
        let application = NSRunningApplication.current
        var hiddenSnapshots = 0
        let hiddenRegistry = RunningApplications(notificationCenter: hiddenCenter, presented: false,
            applicationPath: { _ in .success(path) }, snapshot: { hiddenSnapshots += 1; return [] })
        var publications = 0
        let observation = hiddenRegistry.objectWillChange.sink { publications += 1 }
        func post(_ name: Notification.Name) {
            hiddenCenter.post(name: name, object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: application])
        }
        post(NSWorkspace.didLaunchApplicationNotification)
        post(NSWorkspace.didTerminateApplicationNotification)
        post(NSWorkspace.didLaunchApplicationNotification)
        try check(publications == 0 && hiddenRegistry.application(at: path) === application,
                  "隐藏期间持续更新真实应用索引，不向视图发布中间变化")
        hiddenCenter.post(name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        try check(publications == 1 && hiddenRegistry.failure == .missingApplication(notification: NSWorkspace.didLaunchApplicationNotification.rawValue),
                  "隐藏不能抑制或吞掉通知错误")
        hiddenRegistry.setPresented(true)
        try check(publications == 2 && hiddenRegistry.application(at: path) === application && hiddenSnapshots == 1,
                  "显示时只补发一次最新状态，不重新枚举系统应用")
        hiddenRegistry.setPresented(true)
        post(NSWorkspace.didLaunchApplicationNotification)
        try check(publications == 2, "重复显示和重复启动通知不额外发布")
        post(NSWorkspace.didTerminateApplicationNotification)
        try check(publications == 3 && hiddenRegistry.application(at: path) == nil, "显示期间应用退出立即发布")
        hiddenRegistry.setPresented(false)
        post(NSWorkspace.didTerminateApplicationNotification)
        hiddenRegistry.setPresented(true)
        try check(publications == 3, "隐藏期间无实际变化时显示也无需补发")
        withExtendedLifetime(observation) {}
        print("PASS: pure running-app index, duplicate/multiple-instance lifetimes, PID reuse, path changes, one initial snapshot, observable notification failures, hidden update coalescing and observer cleanup")
    }
}
