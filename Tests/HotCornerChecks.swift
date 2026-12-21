import AppKit

private final class HotCornerTrackingCenter: NotificationCenter, @unchecked Sendable {
    private(set) var observers = Set<ObjectIdentifier>()
    override func addObserver(forName name: Notification.Name?, object: Any?, queue: OperationQueue?, using block: @escaping @Sendable (Notification) -> Void) -> NSObjectProtocol {
        let token = super.addObserver(forName: name, object: object, queue: queue, using: block)
        observers.insert(ObjectIdentifier(token as AnyObject)); return token
    }
    override func removeObserver(_ observer: Any) {
        observers.remove(ObjectIdentifier(observer as AnyObject)); super.removeObserver(observer)
    }
}

@main struct HotCornerChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run(); print("PASS: hot-corner polling, screen changes, sleep/wake and observer cleanup") }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        let center = HotCornerTrackingCenter(); let workspace = HotCornerTrackingCenter()
        var frames = [CGRect(x: -100, y: 0, width: 100, height: 100), CGRect(x: 0, y: 0, width: 200, height: 100)]
        for (corner, expected) in [("bl", CGPoint(x: -100, y: 0)), ("br", CGPoint(x: 200, y: 0)),
                                   ("tl", CGPoint(x: -100, y: 100)), ("tr", CGPoint(x: 200, y: 100))] {
            try check(HotCornerGeometry.points(for: corner, screens: frames) == [expected], "并排屏幕接缝不能触发：\(corner)")
        }
        let upper = CGRect(x: 0, y: 100, width: 200, height: 100)
        try check(HotCornerGeometry.points(for: "bl", screens: [frames[1], upper]) == [.zero], "上下排列应排除水平接缝")
        let offset = frames[1].offsetBy(dx: 0, dy: -40)
        try check(HotCornerGeometry.points(for: "bl", screens: [frames[0], offset]) ==
                  [CGPoint(x: -100, y: 0), CGPoint(x: 0, y: -40)], "错位排列应保留可触及的两个外角")
        var point = CGPoint(x: 50, y: 50); var screenReads = 0; var pointerReads = 0; var entries = 0
        var corner: HotCorner? = HotCorner(center: center, workspaceCenter: workspace, screens: { screenReads += 1; return frames },
                                           pointer: { pointerReads += 1; return point }, onEnter: { entries += 1 })
        corner!.configure("off")
        try check(!corner!.isPolling && center.observers.isEmpty && workspace.observers.isEmpty, "关闭时无轮询和屏幕观察")
        corner!.configure("tr")
        try check(corner!.isPolling && screenReads == 1, "开启时读取一次屏幕")
        for _ in 0..<20 { corner!.check() }
        try check(screenReads == 1, "每个轮询不能枚举屏幕")
        point = CGPoint(x: 200, y: 100); corner!.check(); corner!.check()
        try check(entries == 1, "进入角点只触发一次")
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        let reads = pointerReads; corner!.check()
        try check(!corner!.isPolling && pointerReads == reads, "屏幕睡眠不轮询鼠标")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil); corner!.check()
        try check(corner!.isPolling && entries == 1, "唤醒时已在角点不能重复切换")
        point = CGPoint(x: 50, y: 50); corner!.check(); point = CGPoint(x: 200, y: 100); corner!.check()
        try check(entries == 2, "唤醒后离开再进入仍触发")
        frames = [CGRect(x: 0, y: 0, width: 300, height: 100)]
        center.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        corner!.check(); try check(entries == 2, "旧屏幕角点应失效")
        point = CGPoint(x: 300, y: 100); corner!.check()
        try check(entries == 3, "变更后的屏幕角点应生效")
        corner!.configure("off")
        try check(!corner!.isPolling && center.observers.isEmpty && workspace.observers.isEmpty, "关闭注销定时器和全部观察")
        corner!.configure("tl"); weak let lifetime = corner; corner = nil
        try check(lifetime == nil && center.observers.isEmpty && workspace.observers.isEmpty, "销毁释放定时器和观察")
    }
}
