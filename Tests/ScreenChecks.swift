import AppKit

@main struct ScreenChecks {
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func run() throws {
        let screens = [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: -1440, y: 0, width: 1440, height: 900), CGRect(x: 0, y: 1080, width: 1920, height: 1080)]
        for (bounds, expected) in [
            (CGRect(x: 600, y: 1000, width: 700, height: 80), 0),
            (CGRect(x: -1300, y: 1000, width: 600, height: 70), 1),
            (CGRect(x: 600, y: -80, width: 700, height: 80), 2),
            (CGRect(x: 0, y: 0, width: 1920, height: 1080), 0)
        ] {
            let index = try ScreenPlacement.dockScreenIndex(windowFrames: [bounds], screens: screens, primaryTop: 1080)
            try check(index == expected, "Dock 坐标转换或屏幕匹配错误")
        }
        for frames in [[], [CGRect(x: 9000, y: 0, width: 100, height: 100)], [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: -1440, y: 180, width: 1440, height: 900)]] {
            do { _ = try ScreenPlacement.dockScreenIndex(windowFrames: frames, screens: screens, primaryTop: 1080); throw NSError(domain: "invalid Dock geometry accepted", code: 1) }
            catch LayoutError.invalid { }
        }
        for target in ScreenTarget.allCases {
            var layout = Layout(); layout.screen = target.rawValue
            _ = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout)).validated()
            if CommandLine.arguments.contains("--live") {
                let screen = try ScreenPlacement.resolve(target.rawValue)
                try check(NSScreen.screens.contains(screen), "解析结果必须属于当前显示器")
                print("live \(target.rawValue): \(screen.frame)")
            }
        }
        let frame = CGRect(x: 500, y: 1000, width: 700, height: 80)
        let hiddenRecord: [String: Any] = [kCGWindowOwnerPID as String: NSNumber(value: 42), kCGWindowLayer as String: NSNumber(value: CGWindowLevelForKey(.dockWindow)), kCGWindowBounds as String: frame.dictionaryRepresentation]
        try check(try ScreenPlacement.dockFrames(from: [hiddenRecord], processID: 42) == [frame], "系统契约规定缺少可见性键表示窗口隐藏，仍保留位置")
        var visibleRecord = hiddenRecord; visibleRecord[kCGWindowIsOnscreen as String] = true
        visibleRecord[kCGWindowBounds as String] = CGRect(x: 10, y: 20, width: 50, height: 60).dictionaryRepresentation
        try check(try ScreenPlacement.dockFrames(from: [hiddenRecord, visibleRecord], processID: 42).count == 1, "实际可见 Dock 应排除未显示的历史窗口")
        var invalidRecord = hiddenRecord; invalidRecord[kCGWindowIsOnscreen as String] = "invalid"
        do { _ = try ScreenPlacement.dockFrames(from: [invalidRecord], processID: 42); throw NSError(domain: "invalid flag accepted", code: 1) }
        catch LayoutError.invalid { }
        print("PASS: Dock geometry for main/left/upper displays, ambiguous/missing/offscreen rejection, screen setting persistence")
    }
}
