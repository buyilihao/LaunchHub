// 多触控板捏合输入路由器：按触控设备独立维护 PinchRecognizer，并保证整帧时间戳校验与状态提交的原子性。

import Foundation

/// 单次事件中某个触控设备的完整活跃触点快照；
/// 帧内未出现的设备保持原状态，触点列表为空表示该设备已全部松开。
struct PinchDeviceFrame {
    let device: AnyHashable
    let contacts: [PinchContact]
    let cancelled: Bool
}

struct PinchInputFrame {
    let timestamp: TimeInterval
    let devices: [PinchDeviceFrame]
}

struct DevicePinch {
    let device: AnyHashable
    let direction: PinchRecognizer.Direction
}

/// 按设备隔离识别状态：绝不合并不同触控板的触点，即使它们在同一事件帧中到达。
struct PinchInputRouter {
    private let mode: PinchMode
    private let calibration: PinchCalibration
    private var recognizers: [AnyHashable: PinchRecognizer] = [:]
    private var previousTimestamp: TimeInterval?

    init(mode: PinchMode, calibration: PinchCalibration) throws {
        self.mode = mode
        self.calibration = try calibration.validated()
    }

    mutating func reset() {
        recognizers.removeAll()
        previousTimestamp = nil
    }

    /// 消费一帧多设备触点快照，返回本帧内各设备触发的捏合方向结果。
    mutating func consume(_ frame: PinchInputFrame) throws -> [DevicePinch] {
        guard frame.timestamp.isFinite, frame.timestamp >= 0,
              previousTimestamp.map({ frame.timestamp >= $0 }) ?? true else {
            throw LayoutError.invalid("触控板帧时间无效或顺序错误")
        }
        guard Set(frame.devices.map(\.device)).count == frame.devices.count else {
            throw LayoutError.invalid("触控板帧包含重复设备")
        }
        // 仅在全部设备都通过校验后才提交整帧状态；第二个设备的异常数据绝不能在未返回结果的情况下消耗掉第一个设备的手势。
        var next = recognizers
        var results: [DevicePinch] = []
        for device in frame.devices {
            var recognizer = try next[device.device] ?? PinchRecognizer(mode: mode, calibration: calibration)
            if let direction = try recognizer.consume(device.contacts, timestamp: frame.timestamp, cancelled: device.cancelled) {
                results.append(DevicePinch(device: device.device, direction: direction))
            }
            if device.contacts.isEmpty { next.removeValue(forKey: device.device) }
            else { next[device.device] = recognizer }
        }
        recognizers = next
        previousTimestamp = frame.timestamp
        return results
    }
}
