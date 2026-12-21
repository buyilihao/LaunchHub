// 触控板全局手势事件源：通过会话级只听（listenOnly）CGEventTap 订阅 NSEvent.gesture（事件 29）并解码为 PinchInputFrame。

import AppKit

/// 使用会话级只听 EventTap 监听事件 29（NSEvent.gesture）；
/// 本事件源从不消费系统事件、不主动触发权限弹窗，也不读取键盘文本。
@MainActor final class TrackpadEventSource {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let onFrame: (PinchInputFrame) throws -> Void
    private let onFailure: (String) -> Void
    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    init(onFrame: @escaping (PinchInputFrame) throws -> Void, onFailure: @escaping (String) -> Void) {
        self.onFrame = onFrame
        self.onFailure = onFailure
    }

    isolated deinit { stop() }

    func start() throws {
        if isRunning { return }
        stop()
        let mask = CGEventMask(1) << NSEvent.EventType.gesture.rawValue
        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, pointer in
                if let pointer {
                    MainActor.assumeIsolated {
                        Unmanaged<TrackpadEventSource>.fromOpaque(pointer).takeUnretainedValue().receive(type, event)
                    }
                }
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            throw LayoutError.invalid("无法创建触控板手势监听，请检查系统的辅助功能或输入监控权限。")
        }
        guard let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            CFMachPortInvalidate(newTap)
            throw LayoutError.invalid("无法创建触控板手势事件源")
        }
        tap = newTap; source = newSource
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        guard isRunning else { stop(); throw LayoutError.invalid("触控板手势监听未能启用") }
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        do {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                throw LayoutError.invalid("系统停用了触控板手势监听（\(type == .tapDisabledByTimeout ? "事件处理超时" : "系统输入状态变化")）。请重新启用。")
            }
            guard type.rawValue == NSEvent.EventType.gesture.rawValue else { return }
            guard let native = NSEvent(cgEvent: event), native.type == .gesture else {
                throw LayoutError.invalid("系统触控板事件无法转换为触点数据")
            }
            try onFrame(Self.decode(native))
        } catch {
            stop()
            let message = error.localizedDescription
            DispatchQueue.main.async { [onFailure] in onFailure(message) }
        }
    }

    /// 解码手势 NSEvent 中的全部间接（触控板）触点，按设备分组；即使手指已抬起也保留该设备的空列表以通知释放。
    static func decode(_ event: NSEvent) throws -> PinchInputFrame {
        guard event.type == .gesture else { throw LayoutError.invalid("触点解码器收到非手势事件") }
        var contacts: [AnyHashable: [PinchContact]] = [:]
        var cancelled: Set<AnyHashable> = []
        for touch in event.allTouches() where touch.type == .indirect {
            guard let deviceObject = touch.device as? NSObject,
                  let identityObject = touch.identity as? NSObject else {
                throw LayoutError.invalid("触控板触点缺少可比较的设备或触点身份")
            }
            let device = AnyHashable(deviceObject)
            if contacts[device] == nil { contacts[device] = [] }
            if touch.phase.contains(.cancelled) { cancelled.insert(device) }
            if !touch.phase.intersection(.touching).isEmpty {
                contacts[device, default: []].append(PinchContact(id: AnyHashable(identityObject), position: touch.normalizedPosition))
            }
        }
        return PinchInputFrame(timestamp: event.timestamp, devices: contacts.map {
            PinchDeviceFrame(device: $0.key, contacts: $0.value, cancelled: cancelled.contains($0.key))
        })
    }
}
