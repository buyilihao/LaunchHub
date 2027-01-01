// 触控板滑动与传统鼠标滚轮的翻页输入解析器：将滚轮事件规整为离散翻页步进（+1 下一页 / -1 上一页）。

import AppKit

/// 每次物理触控板滑动手势与传统鼠标连续滚动最多翻一页；惯性（momentum）阶段绝不触发额外翻页。
struct PageWheelInput {
    private var accumulatedX = 0.0
    private var accumulatedY = 0.0
    private var turned = false
    private var lastEvent = -Double.infinity
    private var lastTurn = -Double.infinity
    private var wheelEvent = -Double.infinity
    private var wheelDirection = 0

    mutating func consume(_ event: NSEvent) -> Int? {
        consume(x: event.scrollingDeltaX, y: event.scrollingDeltaY,
                phase: event.phase, momentum: event.momentumPhase,
                precise: event.hasPreciseScrollingDeltas, time: event.timestamp)
    }

    /// 消费一次滚动事件；返回 +1 表示向后翻页、-1 表示向前翻页、nil 表示未达阈值或应忽略。
    mutating func consume(x: Double, y: Double, phase: NSEvent.Phase,
                          momentum: NSEvent.Phase, precise: Bool, time: Double) -> Int? {
        guard momentum.isEmpty else { return nil }
        // AppKit 对普通鼠标滚轮按“行”而非触控板像素上报增量。
        // 快速拨动会连发多个刻度事件：同方向且间隔 0.18 s 内的连续事件视为一次滚动，只翻一页；
        // 停顿后再次滚动或立即反向都会重新响应。
        if !precise {
            let delta = abs(x) > abs(y) ? x : y
            guard delta != 0 else { return nil }
            let direction = delta < 0 ? 1 : -1
            let chained = direction == wheelDirection && time - wheelEvent <= 0.18
            wheelEvent = time
            wheelDirection = direction
            return chained ? nil : direction
        }
        // 无 phase 标记的精确滚动设备按 0.18 s 静默间隔重置手势，并以 0.32 s 冷却期防止单次滑动重复翻页。
        let phased = !phase.isEmpty
        if phase.contains(.began) || (!phased && time - lastEvent > 0.18) {
            accumulatedX = 0; accumulatedY = 0; turned = false
        }
        lastEvent = time
        if phase.contains(.ended) || phase.contains(.cancelled) {
            accumulatedX = 0; accumulatedY = 0; turned = false
            return nil
        }
        guard !turned || !phased else { return nil }
        if !phased && time - lastTurn < 0.32 { return nil }
        accumulatedX += x; accumulatedY += y
        let delta = abs(accumulatedX) > abs(accumulatedY) ? accumulatedX : accumulatedY
        guard abs(delta) >= 24 else { return nil }
        turned = true; lastTurn = time
        accumulatedX = 0; accumulatedY = 0
        return delta < 0 ? 1 : -1
    }
}
