import AppKit

@main struct PinchChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw LayoutError.invalid(message) }
    }
    static func ring(_ count: Int, radius: Double, x: Double = 0.5, y: Double = 0.5, rotation: Double = 0) -> [PinchContact] {
        (0..<count).map { i in
            let angle = Double(i) * 2 * .pi / Double(count) + rotation
            return PinchContact(id: i, position: CGPoint(x: x + cos(angle) * radius, y: y + sin(angle) * radius))
        }
    }
    @MainActor static func main() {
        do { try run(); print("PASS: four-finger pinch geometry, finger ownership, release/cancellation, invalid input, legacy mode convergence, entry calibration and transactional persistence including reconnect") }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        // Controlled trajectory calibration, not a claim of measured hardware sensitivity.
        let calibration = PinchCalibration(inwardRatio: 0.8, outwardRatio: 1.25,
            minimumRadius: 0.04, maximumTranslation: 0.12, maximumDuration: 3)
        try check((try? PinchGestureController.calibration.validated()) != nil, "应用入口捏合校准参数必须通过校验")
        var recognizer = try PinchRecognizer(mode: .four, calibration: calibration)
        try check(try recognizer.consume(ring(4, radius: 0.25), timestamp: 0) == nil, "落指不触发")
        try check(try recognizer.consume(ring(4, radius: 0.23), timestamp: 0.1) == nil, "小幅移动不触发")
        try check(try recognizer.consume(ring(4, radius: 0.18), timestamp: 0.2) == .inward, "四指收拢识别")
        try check(try recognizer.consume(ring(4, radius: 0.1), timestamp: 0.3) == nil, "同一手势只触发一次")
        _ = try recognizer.consume([], timestamp: 0.4)
        _ = try recognizer.consume(ring(4, radius: 0.15), timestamp: 0.5)
        try check(try recognizer.consume(ring(4, radius: 0.21), timestamp: 0.6) == .outward, "松手后可重新识别展开")
        recognizer.reset()
        _ = try recognizer.consume(ring(4, radius: 0.2), timestamp: 0)
        try check(try recognizer.consume(ring(4, radius: 0.2, x: 0.55, rotation: 0.5), timestamp: 0.1) == nil, "平移旋转不是捏合")
        _ = try recognizer.consume(ring(4, radius: 0.2, x: 0.7), timestamp: 0.2)
        try check(try recognizer.consume(ring(4, radius: 0.1), timestamp: 0.3) == nil, "已经形成滑动的序列不能中途变成捏合")
        recognizer.reset()
        _ = try recognizer.consume(ring(4, radius: 0.2), timestamp: 0)
        _ = try recognizer.consume(ring(3, radius: 0.2), timestamp: 0.1)
        try check(try recognizer.consume(ring(3, radius: 0.1), timestamp: 0.2) == nil, "中途抬指不能继续识别")
        recognizer.reset()
        _ = try recognizer.consume(ring(4, radius: 0.2), timestamp: 0)
        _ = try recognizer.consume(ring(3, radius: 0.2), timestamp: 0.1)
        _ = try recognizer.consume(ring(4, radius: 0.2), timestamp: 0.2)
        try check(try recognizer.consume(ring(4, radius: 0.1), timestamp: 0.3) == nil, "局部抬指再落下不能重复识别")
        recognizer.reset()
        _ = try recognizer.consume(ring(4, radius: 0.2), timestamp: 0)
        let replaced = ring(4, radius: 0.1).map { PinchContact(id: ($0.id.base as! Int) + 10, position: $0.position) }
        try check(try recognizer.consume(replaced, timestamp: 0.1) == nil, "新身份触点不能产生假收缩")
        recognizer.reset()
        _ = try recognizer.consume(ring(4, radius: 0.2), timestamp: 0)
        try check(try recognizer.consume(ring(4, radius: 0.1), timestamp: 4) == nil, "过期手势不触发")
        recognizer.reset()
        _ = try recognizer.consume(ring(4, radius: 0.2), timestamp: 0, cancelled: true)
        try check(try recognizer.consume(ring(4, radius: 0.1), timestamp: 0.1) == nil, "取消后等待完整释放")
        recognizer.reset()
        _ = try recognizer.consume(ring(4, radius: 0.001), timestamp: 0)
        try check(try recognizer.consume(ring(4, radius: 0.002), timestamp: 0.1) == nil, "微小半径不能被比值放大")
        recognizer.reset()
        _ = try recognizer.consume(ring(3, radius: 0.2), timestamp: 0)
        try check(try recognizer.consume(ring(3, radius: 0.1), timestamp: 0.1) == nil, "三指不触发四指捏合")
        recognizer.reset()
        _ = try recognizer.consume(ring(5, radius: 0.2), timestamp: 0)
        try check(try recognizer.consume(ring(5, radius: 0.1), timestamp: 0.1) == nil, "五指不触发四指捏合")
        var off = try PinchRecognizer(mode: .off, calibration: calibration)
        _ = try off.consume(ring(4, radius: 0.2), timestamp: 0)
        try check(try off.consume(ring(4, radius: 0.1), timestamp: 1) == nil, "关闭模式不识别")

        func rejects(_ operation: () throws -> Void, _ message: String) throws {
            var rejected = false
            do { try operation() } catch { rejected = true }
            try check(rejected, message)
        }
        try rejects({ _ = try recognizer.consume([PinchContact(id: 1, position: .zero), PinchContact(id: 1, position: .zero)], timestamp: 1) }, "重复身份必须报告错误")
        try rejects({ _ = try recognizer.consume([PinchContact(id: 1, position: CGPoint(x: Double.nan, y: 0))], timestamp: 1) }, "非有限坐标必须报告错误")
        try rejects({ _ = try recognizer.consume([], timestamp: -1) }, "负时间必须报告错误")
        try rejects({ _ = try recognizer.consume([], timestamp: 0) }, "倒序时间必须报告错误")
        try rejects({ _ = try PinchRecognizer(mode: .four, calibration: PinchCalibration(inwardRatio: 1, outwardRatio: 1.2, minimumRadius: 0.1, maximumTranslation: 0.1, maximumDuration: 3)) }, "参数错误不能使用默认值代替")

        for mode in PinchMode.allCases {
            var layout = Layout(); layout.pinchMode = mode
            let decoded = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout)).validated()
            try check(decoded.pinchMode == mode, "所有模式应往返保存")
        }
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Layout())) as! [String: Any]
        legacy.removeValue(forKey: "pinchMode")
        let decoded = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy))
        try check(decoded.pinchMode == .off, "旧布局不能自动开启监听")
        legacy["pinchMode"] = "unknown"
        try rejects({ _ = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy)) }, "未知模式必须拒绝")
        for legacyValue in ["fourOrFive", "three", "five"] {
            legacy["pinchMode"] = legacyValue
            let migrated = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy))
            try check(migrated.pinchMode == .four, "旧版 \(legacyValue) 模式应收敛为四指捏合")
        }
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let store = Store(stateURL: directory.appendingPathComponent("layout.json"))
        try rejects({ try store.updatePinchMode(.four) }, "未接入服务时不能假装保存成功")
        var transitions: [PinchMode] = []
        store.onPinchModeChange = { transitions.append($0) }
        try store.updatePinchMode(.four)
        try check(Store(stateURL: store.stateURL).layout.pinchMode == .four && transitions == [.four], "启用成功后保存")
        try store.updatePinchMode(.four)
        try check(store.layout.pinchMode == .four && transitions == [.four, .four], "重复开启当前手势可重新连接监听")
        store.onPinchModeChange = { if $0 == .off { throw LayoutError.invalid("registration failed") } }
        try rejects({ try store.updatePinchMode(.off) }, "监听失败应传出错误")
        try check(store.layout.pinchMode == .four, "监听失败保留原设置")
        let blocked = directory.appendingPathComponent("blocked"); try Data("file".utf8).write(to: blocked)
        let broken = Store(stateURL: blocked.appendingPathComponent("layout.json"))
        transitions = []; broken.onPinchModeChange = { transitions.append($0) }
        try rejects({ try broken.updatePinchMode(.four) }, "写盘失败应传出错误")
        try check(broken.layout.pinchMode == .off && transitions == [.four, .off], "写盘失败回滚监听")
    }
}
