// 系统 Launchpad 功能键（Fn 标记键码）全局拦截器：通过会话级 CGEventTap 捕获并消费系统启动台键事件。

import AppKit

/// 系统启动台键属于带 Fn 标记的功能键事件，而非普通 F4（118）；
/// 这些键码（129/130/131/177）对应 macOS 系统功能键编码。
struct SystemLaunchKeyFilter {
    enum Decision: Equatable { case passThrough, consume, activate }
    private var held: Set<Int64> = []
    mutating func reset() { held.removeAll() }
    /// 仅在首次按下时返回 .activate，按住自动重复及成对 keyUp 返回 .consume 以彻底阻止系统启动台弹出。
    mutating func handle(type: CGEventType, code: Int64, function: Bool, repeatKey: Bool) -> Decision {
        if type == .keyUp { return held.remove(code) == nil ? .passThrough : .consume }
        guard type == .keyDown, function, [129, 130, 131, 177].contains(code) else { return .passThrough }
        let first = held.insert(code).inserted
        return first && !repeatKey ? .activate : .consume
    }
}

/// F4（启动台键）事件监听控制器：依赖辅助功能权限创建会话级 CGEventTap，并在系统停用监听时上报失败。
@MainActor final class SystemLaunchKeyController {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var filter = SystemLaunchKeyFilter()
    var onActivate: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func setEnabled(_ enabled: Bool) throws {
        if !enabled { stop(); return }
        guard AXIsProcessTrusted() else {
            throw LayoutError.invalid("F4（启动台键）需要辅助功能权限。请在系统设置 → 隐私与安全性 → 辅助功能中允许 LaunchHub，然后重新连接。")
        }
        if isRunning { return }
        stop()
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, pointer in
                guard let pointer else { return Unmanaged.passUnretained(event) }
                return MainActor.assumeIsolated {
                    Unmanaged<SystemLaunchKeyController>.fromOpaque(pointer).takeUnretainedValue().handle(type, event)
                }
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            throw LayoutError.invalid("无法创建 F4（启动台键）事件监听，请检查辅助功能权限。")
        }
        guard let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            CFMachPortInvalidate(newTap)
            throw LayoutError.invalid("无法创建 F4（启动台键）事件源")
        }
        tap = newTap; source = newSource
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        guard isRunning else { stop(); throw LayoutError.invalid("F4（启动台键）监听未能启用") }
    }
    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil; filter.reset()
    }
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // 显式暴露失败状态；已被系统停用的监听器绝不能伪装成仍在运行。
            stop()
            DispatchQueue.main.async { [weak self] in
                self?.onFailure?("系统停用了 F4（启动台键）监听（\(type == .tapDisabledByTimeout ? "事件处理超时" : "系统输入状态变化")）。请在设置中重新连接。")
            }
            return Unmanaged.passUnretained(event)
        }
        let result = filter.handle(type: type, code: event.getIntegerValueField(.keyboardEventKeycode),
                                   function: event.flags.contains(.maskSecondaryFn),
                                   repeatKey: event.getIntegerValueField(.keyboardEventAutorepeat) != 0)
        if result == .activate { DispatchQueue.main.async { [weak self] in if self?.isRunning == true { self?.onActivate?() } } }
        return result == .passThrough ? Unmanaged.passUnretained(event) : nil
    }
}
