// 触控板捏合手势控制器：将全局手势事件源、按设备隔离的识别路由与启动台入口动作连接起来。

import AppKit

/// 管理捏合手势监听生命周期：按当前模式启动或停止会话级事件监听，
/// 识别到内捏或外张时派发方向，监听失败时上报原因并保留已配置的模式以便重新连接。
@MainActor final class PinchGestureController {
    /// 应用入口显式提供的识别阈值；几何识别层不内置隐式默认校准。
    nonisolated static let calibration = PinchCalibration(inwardRatio: 0.8, outwardRatio: 1.25,
        minimumRadius: 0.04, maximumTranslation: 0.12, maximumDuration: 3)

    private let calibration: PinchCalibration
    private var source: TrackpadEventSource?
    private var router: PinchInputRouter?
    private(set) var mode: PinchMode = .off
    var onGesture: ((PinchRecognizer.Direction) -> Void)?
    var onFailure: ((String) -> Void)?
    var isRunning: Bool { source?.isRunning ?? false }

    init(calibration: PinchCalibration = PinchGestureController.calibration) {
        self.calibration = calibration
    }

    /// 按模式启用或切换监听；关闭模式立即释放事件源，启动失败时抛出错误且不改变当前模式。
    func setMode(_ mode: PinchMode) throws {
        guard mode != .off else {
            stop()
            self.mode = .off
            return
        }
        let nextRouter = try PinchInputRouter(mode: mode, calibration: calibration)
        if source == nil {
            source = TrackpadEventSource(onFrame: { [weak self] frame in
                try self?.consume(frame)
            }, onFailure: { [weak self] message in
                self?.onFailure?(message)
            })
        }
        try source?.start()
        router = nextRouter
        self.mode = mode
    }

    func stop() {
        source?.stop()
        source = nil
        router = nil
    }

    /// 消费一帧触点数据并派发识别结果；解析错误经由事件源停止监听并上报。
    func consume(_ frame: PinchInputFrame) throws {
        guard let results = try router?.consume(frame) else { return }
        for pinch in results {
            // 手势识别发生在事件监听回调中，异步切回主队列执行窗口显隐以免阻塞事件处理。
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRunning else { return }
                self.onGesture?(pinch.direction)
            }
        }
    }
}
