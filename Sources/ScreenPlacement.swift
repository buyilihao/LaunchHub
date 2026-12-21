// 启动台目标显示器解析：支持主屏、当前激活屏、鼠标所在屏以及 Dock 所在屏定位。
// 通过 Core Graphics 窗口列表反推 Dock 归属屏幕，处理自动隐藏离屏与坐标系原点翻转。

import AppKit

/// 根据 ScreenTarget 策略解析启动台窗口应展示的目标 NSScreen。
enum ScreenPlacement {
    @MainActor static func resolve(_ target: String) throws -> NSScreen {
        guard let mode = ScreenTarget(rawValue: target) else { throw LayoutError.invalid("未知的显示器选择") }
        let screens = NSScreen.screens
        guard let primary = screens.first else { throw LayoutError.invalid("没有可用的显示器") }
        switch mode {
        case .main: return primary
        case .active:
            guard let active = NSScreen.main else { throw LayoutError.invalid("无法确定当前激活屏幕") }
            return active
        case .cursor:
            guard let cursor = screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) else {
                throw LayoutError.invalid("鼠标不在任何可用显示器内")
            }
            return cursor
        case .dock:
            guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
                throw LayoutError.invalid("Dock 未运行，无法确定其所在屏幕")
            }
            guard let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
                throw LayoutError.invalid("无法读取 Dock 的窗口位置")
            }
            let frames = try dockFrames(from: windows, processID: dock.processIdentifier)
            let index = try dockScreenIndex(windowFrames: frames, screens: screens.map(\.frame), primaryTop: primary.frame.maxY)
            return screens[index]
        }
    }

    /// 筛选 Dock 进程位于 dockWindow 层级的窗口边界；若全部离屏则回退至离屏记录。
    static func dockFrames(from windows: [[String: Any]], processID: Int32) throws -> [CGRect] {
            var frames: [(rect: CGRect, visible: Bool)] = []
            for window in windows where (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == processID &&
                (window[kCGWindowLayer as String] as? NSNumber)?.intValue == Int(CGWindowLevelForKey(.dockWindow)) {
                guard let data = window[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: data), !rect.isEmpty else {
                    throw LayoutError.invalid("Dock 的窗口位置数据不完整")
                }
                // 按 CGWindow.h 规范，缺失 kCGWindowIsOnscreen 键即视为 false。
                let visible: Bool
                if let value = window[kCGWindowIsOnscreen as String] {
                    guard let flag = value as? Bool else { throw LayoutError.invalid("Dock 的窗口可见状态无效") }
                    visible = flag
                } else { visible = false }
                frames.append((rect, visible))
            }
            // 开启自动隐藏的 Dock 即使在屏幕外也仍保留窗口几何信息。
            let visible = frames.filter(\.visible)
            return (visible.isEmpty ? frames : visible).map(\.rect)
    }

    /// WindowServer 窗口坐标以左上角为原点，NSScreen 以左下角为原点；转换后按最大重叠面积确定唯一屏幕索引。
    static func dockScreenIndex(windowFrames: [CGRect], screens: [CGRect], primaryTop: CGFloat) throws -> Int {
        guard !windowFrames.isEmpty else { throw LayoutError.invalid("没有找到 Dock 的位置，无法选择其所在屏幕") }
        var matches = Set<Int>()
        for frame in windowFrames {
            let converted = CGRect(x: frame.minX, y: primaryTop - frame.maxY, width: frame.width, height: frame.height)
            let areas = screens.map { screen -> CGFloat in
                let overlap = screen.intersection(converted)
                return overlap.isNull ? 0 : overlap.width * overlap.height
            }
            guard let largest = areas.max(), largest > 0 else { throw LayoutError.invalid("Dock 的位置不在当前显示器范围内") }
            let indexes = areas.indices.filter { areas[$0] == largest }
            guard indexes.count == 1 else { throw LayoutError.invalid("Dock 跨越多个显示器，无法唯一确定所在屏幕") }
            matches.insert(indexes[0])
        }
        guard matches.count == 1, let index = matches.first else {
            throw LayoutError.invalid("Dock 在多个屏幕上存在窗口，无法唯一确定目标屏幕")
        }
        return index
    }
}
