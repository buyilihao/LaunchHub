// 设置面板自定义快捷键录制控件：通过原生 NSButton First Responder 直接捕获组合键与取消操作。

import SwiftUI
import AppKit

/// 自定义快捷键录制行，管理录制期间的旧热键暂停、错误提示与视图消失时自动退出录制。
struct ShortcutRecorder: View {
    @ObservedObject var store: Store
    @State private var message: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("自定义快捷键")
                Spacer()
                RecorderButton(recording: store.recordingShortcut, title: store.layout.customShortcut?.display ?? "录制…", start: start, capture: capture, cancel: stop)
                    .frame(width: 170, height: 28)
                if store.recordingShortcut { Button("取消") { stop() } }
                else if store.layout.customShortcut != nil {
                    Button("清除") {
                        do { try store.updateShortcut(store.layout.shortcut == "custom" ? "off" : store.layout.shortcut, clearCustom: true); message = nil }
                        catch { message = error.localizedDescription }
                    }
                }
            }
            if let message { Text(message).foregroundStyle(.red).font(.callout) }
        }.onDisappear { stop() }
    }
    func start() -> Bool {
        message = nil
        do { try store.beginShortcutRecording(); return true }
        catch { message = error.localizedDescription; return false }
    }
    func capture(_ event: NSEvent) {
        do { try store.updateShortcut("custom", custom: ShortcutEvent.capture(event)); stop() }
        catch { message = error.localizedDescription }
    }
    func stop() {
        guard store.recordingShortcut else { return }
        do { try store.endShortcutRecording() } catch { message = error.localizedDescription; store.error = error.localizedDescription }
    }
}

/// 作为 First Responder 可直接接收 keyDown、performKeyEquivalent 与取消操作，
/// 包括由辅助功能客户端而非应用事件循环直接派发的键盘事件。
private struct RecorderButton: NSViewRepresentable {
    let recording: Bool
    let title: String
    let start: () -> Bool
    let capture: (NSEvent) -> Void
    let cancel: () -> Void
    func makeNSView(context: Context) -> KeyButton {
        let button = KeyButton(); button.bezelStyle = .rounded; button.target = button; button.action = #selector(KeyButton.clicked)
        return button
    }
    func updateNSView(_ button: KeyButton, context: Context) {
        button.start = start; button.capture = capture; button.cancel = cancel
        button.recording = recording
        button.title = recording ? "按下快捷键…" : title
        button.setAccessibilityLabel(recording ? "正在录制快捷键，Escape 取消" : "录制自定义快捷键")
    }
    final class KeyButton: NSButton {
        var recording = false
        var start: (() -> Bool)?
        var capture: ((NSEvent) -> Void)?
        var cancel: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }
        @objc func clicked() {
            if recording { recording = false; cancel?() }
            else if start?() == true { recording = true; window?.makeFirstResponder(self) }
        }
        override func keyDown(with event: NSEvent) {
            guard recording else { super.keyDown(with: event); return }
            // 单独按下 Escape（keyCode 53）取消录制，带修饰键的 Escape 仍允许作为快捷键录制。
            if event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty { cancelOperation(nil) }
            else { capture?(event) }
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard recording else { return super.performKeyEquivalent(with: event) }
            // 录制态下拦截 ⌘ 等快捷键等价事件并转交 keyDown，防止被菜单栏快捷键抢先响应。
            keyDown(with: event); return true
        }
        override func cancelOperation(_ sender: Any?) { if recording { recording = false; cancel?() } else { super.cancelOperation(sender) } }
        override func resignFirstResponder() -> Bool {
            if recording { recording = false; cancel?() }
            return super.resignFirstResponder()
        }
    }
}
