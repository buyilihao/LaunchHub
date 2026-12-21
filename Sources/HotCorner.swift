// 屏幕触发角几何计算与轮询控制器：识别多屏桌面外边界有效角点，并在屏幕配置变更或休眠/唤醒时启停检测。

import AppKit

/// 多显示器环境下的触发角纯几何判定，过滤两块屏幕拼接处的内部共享角点。
struct HotCornerGeometry {
    /// 计算指定触发角（"tl"/"tr"/"bl"/"br"）在当前多屏拓扑中所有朝向桌面外部的有效顶点。
    static func points(for corner: String, screens: [CGRect]) -> [CGPoint] {
        let left: Bool, bottom: Bool
        switch corner {
        case "tl": (left, bottom) = (true, false)
        case "tr": (left, bottom) = (false, false)
        case "bl": (left, bottom) = (true, true)
        case "br": (left, bottom) = (false, true)
        default: return []
        }
        return screens.compactMap { frame in
            let x = left ? frame.minX : frame.maxX
            let y = bottom ? frame.minY : frame.maxY
            // 汇交于此角的两条边必须都朝向桌面外侧；使用紧贴各边内侧的区间，
            // 从而在两块屏幕仅部分错位接壤时也能在角点局部做出准确判断。
            let sharedEdge = screens.contains { other in
                let beyondX = left ? other.minX < x && x <= other.maxX : other.minX <= x && x < other.maxX
                let beyondY = bottom ? other.minY < y && y <= other.maxY : other.minY <= y && y < other.maxY
                let insideX = left ? other.minX <= x && x < other.maxX : other.minX < x && x <= other.maxX
                let insideY = bottom ? other.minY <= y && y < other.maxY : other.minY < y && y <= other.maxY
                return (beyondX && insideY) || (beyondY && insideX)
            }
            return sharedEdge ? nil : CGPoint(x: x, y: y)
        }
    }
    /// 指针进入任一有效角点 3 pt 容差框内即判定命中。
    static func contains(_ pointer: CGPoint, points: [CGPoint]) -> Bool {
        points.contains { abs(pointer.x - $0.x) < 3 && abs(pointer.y - $0.y) < 3 }
    }
}

/// 触发角轮询控制器：通过主线程低频定时器（200 ms）在指针首次进入角落时触发回调，屏幕休眠时暂停轮询。
@MainActor final class HotCorner {
    private var timer: Timer?
    private var screenObserver: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var corner = "off"
    private var points: [CGPoint] = []
    private var entered = false
    private var sleeping = false
    private let screens: () -> [CGRect]
    private let pointer: () -> CGPoint
    private let onEnter: () -> Void
    private let center: NotificationCenter
    private let workspaceCenter: NotificationCenter
    var isPolling: Bool { timer != nil }

    init(center: NotificationCenter = .default, workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         screens: @escaping () -> [CGRect] = { NSScreen.screens.map(\.frame) },
         pointer: @escaping () -> CGPoint = { NSEvent.mouseLocation }, onEnter: @escaping () -> Void) {
        self.center = center; self.workspaceCenter = workspaceCenter
        self.screens = screens; self.pointer = pointer; self.onEnter = onEnter
    }
    isolated deinit { stop() }

    func configure(_ corner: String) {
        guard corner != self.corner else { return }
        stop()
        self.corner = corner
        guard corner != "off" else { return }
        points = HotCornerGeometry.points(for: corner, screens: screens())
        screenObserver = center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshScreens() }
        }
        workspaceObservers = [
            workspaceCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sleep() }
            },
            workspaceCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.wake() }
            }
        ]
        startTimer()
    }
    func stop() {
        stopTimer()
        if let screenObserver { center.removeObserver(screenObserver) }
        screenObserver = nil
        workspaceObservers.forEach(workspaceCenter.removeObserver); workspaceObservers = []
        corner = "off"; points = []; entered = false; sleeping = false
    }
    private func startTimer() {
        guard corner != "off", !sleeping, timer == nil else { return }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.04
        RunLoop.main.add(timer, forMode: .default)
        self.timer = timer
    }
    private func stopTimer() { timer?.invalidate(); timer = nil }
    /// 检查指针是否由外部新进入触发角（边沿触发，停留角内不会重复回调）。
    func check() {
        guard corner != "off", !sleeping else { return }
        let hit = HotCornerGeometry.contains(pointer(), points: points)
        if hit && !entered { onEnter() }
        entered = hit
    }
    /// 屏幕拓扑变化后重算有效角点，并同步当前指针的进入状态，避免配置切换瞬间误触发。
    private func refreshScreens() {
        points = HotCornerGeometry.points(for: corner, screens: screens())
        entered = HotCornerGeometry.contains(pointer(), points: points)
    }
    private func sleep() { sleeping = true; stopTimer() }
    private func wake() { sleeping = false; refreshScreens(); startTimer() }
}
