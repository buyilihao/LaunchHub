// 触控板多指捏合几何识别状态机：纯几何算法层，根据归一化触点质心与均方根半径变化判定内捏/外张手势。

import Foundation

extension PinchMode {
    func accepts(_ count: Int) -> Bool {
        switch self {
        case .off: return false
        case .three: return count == 3
        case .fourOrFive: return count == 4 || count == 5
        case .five: return count == 5
        }
    }
    var maximumCount: Int { self == .off ? 0 : self == .three ? 3 : 5 }
}

/// 单个触控设备上的活跃触点；id 必须跨帧保持 NSTouch identity 的等价性。
struct PinchContact {
    let id: AnyHashable
    let position: CGPoint
}

/// 不提供隐式默认校准参数：事件接入层必须显式传入实测阈值并通过 validated() 校验。
struct PinchCalibration {
    let inwardRatio: Double
    let outwardRatio: Double
    let minimumRadius: Double
    let maximumTranslation: Double
    let maximumDuration: TimeInterval

    func validated() throws -> Self {
        guard inwardRatio.isFinite, inwardRatio > 0, inwardRatio < 1,
              outwardRatio.isFinite, outwardRatio > 1,
              minimumRadius.isFinite, minimumRadius > 0, minimumRadius <= 1,
              maximumTranslation.isFinite, maximumTranslation > 0, maximumTranslation <= 2,
              maximumDuration.isFinite, maximumDuration > 0 else {
            throw LayoutError.invalid("捏合识别参数无效")
        }
        return self
    }
}

/// 几何判定与手势序列所有权完全独立于全局输入权限；
/// 单次触摸序列最多产出一次方向结果，且必须等待全部手指抬起后才能开始下一轮识别。
struct PinchRecognizer {
    enum Direction: Equatable { case inward, outward }
    private struct Tracking {
        var ids: Set<AnyHashable>
        var center: CGPoint
        var radius: Double
        let startedAt: TimeInterval
    }
    let mode: PinchMode
    let calibration: PinchCalibration
    private var tracking: Tracking?
    private var waitingForRelease = false
    private var previousTimestamp: TimeInterval?

    init(mode: PinchMode, calibration: PinchCalibration) throws {
        self.mode = mode
        self.calibration = try calibration.validated()
    }

    mutating func reset() {
        tracking = nil; waitingForRelease = false; previousTimestamp = nil
    }

    /// 消费单台触控设备当前帧的全部活跃触点；识别到有效内捏或外张时返回对应方向并锁定至手指全部抬起。
    mutating func consume(_ contacts: [PinchContact], timestamp: TimeInterval, cancelled: Bool = false) throws -> Direction? {
        guard timestamp.isFinite, timestamp >= 0,
              previousTimestamp.map({ timestamp >= $0 }) ?? true else {
            throw LayoutError.invalid("触控板事件时间无效或顺序错误")
        }
        let ids = Set(contacts.map(\.id))
        guard ids.count == contacts.count,
              contacts.allSatisfy({ $0.position.x.isFinite && $0.position.y.isFinite &&
                  (0...1).contains($0.position.x) && (0...1).contains($0.position.y) }) else {
            throw LayoutError.invalid("触控板事件包含重复触点或无效位置")
        }
        previousTimestamp = timestamp
        if contacts.isEmpty { tracking = nil; waitingForRelease = false; return nil }
        if cancelled { tracking = nil; waitingForRelease = true; return nil }
        guard mode != .off, !waitingForRelease else { return nil }
        // 四指触摸序列中途抬起一指不能转为三指快捷手势，直接锁定直至全部手指抬起。
        if contacts.count > mode.maximumCount {
            tracking = nil; waitingForRelease = true; return nil
        }
        guard mode.accepts(contacts.count) else {
            if tracking != nil { tracking = nil; waitingForRelease = true }
            return nil
        }
        let geometry = Self.geometry(contacts)
        guard var baseline = tracking else {
            guard geometry.radius >= calibration.minimumRadius else { return nil }
            tracking = Tracking(ids: ids, center: geometry.center, radius: geometry.radius, startedAt: timestamp)
            return nil
        }
        if timestamp - baseline.startedAt > calibration.maximumDuration {
            tracking = nil; waitingForRelease = true; return nil
        }
        if ids != baseline.ids {
            // 4/5 指模式下允许后续补落第五指，但新增触点带来的几何跳变不是捏合运动，需以新触点集重置基线。
            if mode == .fourOrFive, ids.isSuperset(of: baseline.ids), ids.count == 5,
               geometry.radius >= calibration.minimumRadius {
                baseline.ids = ids; baseline.center = geometry.center; baseline.radius = geometry.radius
                tracking = baseline
            } else {
                tracking = nil; waitingForRelease = true
            }
            return nil
        }
        let translation = hypot(geometry.center.x - baseline.center.x, geometry.center.y - baseline.center.y)
        if translation > calibration.maximumTranslation {
            tracking = nil; waitingForRelease = true; return nil
        }
        let ratio = geometry.radius / baseline.radius
        let direction: Direction?
        if ratio <= calibration.inwardRatio { direction = .inward }
        else if ratio >= calibration.outwardRatio { direction = .outward }
        else { direction = nil }
        if direction != nil { tracking = nil; waitingForRelease = true }
        return direction
    }

    /// 计算触点集合的几何质心与均方根（RMS）半径，用作捏合聚拢/张开的尺度指标。
    private static func geometry(_ contacts: [PinchContact]) -> (center: CGPoint, radius: Double) {
        let count = Double(contacts.count)
        let center = CGPoint(x: contacts.reduce(0) { $0 + $1.position.x } / count,
                             y: contacts.reduce(0) { $0 + $1.position.y } / count)
        let squared = contacts.reduce(0.0) { sum, contact in
            let x = contact.position.x - center.x, y = contact.position.y - center.y
            return sum + x * x + y * y
        }
        return (center, sqrt(squared / count))
    }
}
