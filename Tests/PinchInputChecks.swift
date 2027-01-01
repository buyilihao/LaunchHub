import AppKit

@main struct PinchInputChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw LayoutError.invalid(message) }
    }
    static func ring(_ count: Int, _ radius: Double) -> [PinchContact] {
        (0..<count).map { index in
            let angle = Double(index) * 2 * .pi / Double(count)
            // Each frame creates fresh objects: NSObject equality, not pointer identity,
            // must keep the same contact associated across frames.
            return PinchContact(id: AnyHashable(NSString(string: "finger-\(index)")),
                position: CGPoint(x: 0.5 + cos(angle) * radius, y: 0.5 + sin(angle) * radius))
        }
    }
    static func device(_ name: String, _ count: Int, _ radius: Double, cancelled: Bool = false) -> PinchDeviceFrame {
        PinchDeviceFrame(device: AnyHashable(NSString(string: name)), contacts: ring(count, radius), cancelled: cancelled)
    }
    static func reject(_ action: () throws -> Void, _ message: String) throws {
        do { try action() } catch { return }
        throw LayoutError.invalid(message)
    }
    @MainActor static func main() {
        do { try run(); print("PASS: per-device four-finger pinch routing, object equality, release/cancel, atomic frame validation and native event type rejection") }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        let calibration = PinchCalibration(inwardRatio: 0.8, outwardRatio: 1.25,
            minimumRadius: 0.04, maximumTranslation: 0.12, maximumDuration: 3)
        var router = try PinchInputRouter(mode: .four, calibration: calibration)
        _ = try router.consume(PinchInputFrame(timestamp: 0, devices: [device("A", 2, 0.2), device("B", 1, 0.2)]))
        let separate = try router.consume(PinchInputFrame(timestamp: 0.1, devices: [device("A", 2, 0.1), device("B", 1, 0.1)]))
        try check(separate.isEmpty, "不同设备的触点不能合成四指捏合")
        router.reset()
        _ = try router.consume(PinchInputFrame(timestamp: 0, devices: [device("A", 4, 0.2), device("B", 4, 0.15)]))
        let both = try router.consume(PinchInputFrame(timestamp: 0.1, devices: [device("A", 4, 0.15), device("B", 4, 0.2)]))
        try check(both.count == 2 && both[0].device == AnyHashable(NSString(string: "A")) && both[0].direction == .inward && both[1].direction == .outward,
                  "两个设备应独立识别方向，重新创建的相等身份应连续追踪")
        let held = try router.consume(PinchInputFrame(timestamp: 0.2, devices: [device("A", 4, 0.1)]))
        try check(held.isEmpty, "已识别的设备不能重复触发")
        _ = try router.consume(PinchInputFrame(timestamp: 0.3, devices: [device("A", 0, 0)]))
        _ = try router.consume(PinchInputFrame(timestamp: 0.4, devices: [device("A", 4, 0.2)]))
        let resumed = try router.consume(PinchInputFrame(timestamp: 0.5, devices: [device("A", 4, 0.1), device("B", 4, 0.25)]))
        try check(resumed.count == 1 && resumed[0].device == AnyHashable(NSString(string: "A")), "A 释放后可重启，不能重置未释放的 B")

        router.reset()
        _ = try router.consume(PinchInputFrame(timestamp: 0, devices: [device("A", 4, 0.2), device("B", 4, 0.2)]))
        _ = try router.consume(PinchInputFrame(timestamp: 0.1, devices: [device("A", 4, 0.18, cancelled: true)]))
        let cancelled = try router.consume(PinchInputFrame(timestamp: 0.2, devices: [device("A", 4, 0.1), device("B", 4, 0.1)]))
        try check(cancelled.count == 1 && cancelled[0].device == AnyHashable(NSString(string: "B")), "取消 A 应只终止 A")

        router.reset()
        _ = try router.consume(PinchInputFrame(timestamp: 0, devices: [device("A", 4, 0.2)]))
        let duplicate = PinchDeviceFrame(device: "B", contacts: [PinchContact(id: 1, position: .zero), PinchContact(id: 1, position: .zero)], cancelled: false)
        try reject({ _ = try router.consume(PinchInputFrame(timestamp: 1, devices: [device("A", 4, 0.1), duplicate])) }, "重复触点应拒绝整帧")
        let corrected = try router.consume(PinchInputFrame(timestamp: 0.5, devices: [device("A", 4, 0.1)]))
        try check(corrected.count == 1, "失败帧不能消耗前面设备的识别结果或更新时间")
        try reject({ _ = try router.consume(PinchInputFrame(timestamp: 0.6, devices: [device("A", 0, 0), device("A", 0, 0)])) }, "重复设备应拒绝")
        try reject({ _ = try router.consume(PinchInputFrame(timestamp: .nan, devices: [])) }, "NaN 时间应拒绝")
        try reject({ _ = try router.consume(PinchInputFrame(timestamp: 0.2, devices: [])) }, "乱序时间应拒绝")
        router.reset()
        _ = try router.consume(PinchInputFrame(timestamp: 0, devices: [device("A", 4, 0.2)]))
        _ = try router.consume(PinchInputFrame(timestamp: 0.1, devices: []))
        let absent = try router.consume(PinchInputFrame(timestamp: 0.2, devices: [device("A", 4, 0.1)]))
        try check(absent.count == 1, "没有设备数据的事件不能冒充该设备释放")

        guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 118) else {
            throw LayoutError.invalid("无法构造只用于解码拒绝检查的本地事件")
        }
        // This object is never posted to the event system and no listener is started.
        try reject({ _ = try TrackpadEventSource.decode(key) }, "触点解码不能接受键盘事件")
    }
}
