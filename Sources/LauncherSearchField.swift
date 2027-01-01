// 原生 AppKit 搜索输入框：直接通过窗口第一响应者管理焦点，避免 SwiftUI FocusState 切换驱动整棵视图树重算。

import AppKit
import SwiftUI

/// 隐藏但保持挂载的根图层可能仍持有搜索框；焦点仅通过窗口第一响应者状态按需应用。
@MainActor final class SearchFieldFocusController {
    private weak var field: LauncherSearchFieldView?
    private var wantsFocus = false

    func attach(_ field: LauncherSearchFieldView) {
        if self.field !== field {
            if let old = self.field, old.window != nil,
               old.currentEditor() != nil || old.window?.firstResponder === old {
                old.window?.makeFirstResponder(nil)
            }
            self.field = field
            field.onWindowChange = { [weak self, weak field] in
                guard let self, let field, self.field === field else { return }
                if self.wantsFocus { self.applyFocusIfNeeded() }
            }
        }
        if wantsFocus { applyFocusIfNeeded() }
    }

    func request(_ focused: Bool) {
        wantsFocus = focused
        if focused { applyFocusIfNeeded() } else { suspendInput() }
    }

    private func applyFocusIfNeeded() {
        guard let field, let window = field.window else { return }
        if let editor = field.currentEditor() as? NSTextView {
            if !editor.isEditable { editor.isEditable = true }
            if !editor.isSelectable { editor.isSelectable = true }
            return
        }
        if window.firstResponder === field { return }
        guard window.attachedSheet == nil else { return }
        window.makeFirstResponder(field)
    }

    /// 失焦时保留字段编辑器仅关闭可编辑性，避免展开/收起文件夹反复触发 NSTextField 可编辑态切换与 SwiftUI 响应者链刷新。
    private func suspendInput() {
        guard let field, let editor = field.currentEditor() as? NSTextView else { return }
        if editor.isEditable { editor.isEditable = false }
        if editor.isSelectable { editor.isSelectable = false }
        let end = (editor.string as NSString).length
        if editor.selectedRange() != NSRange(location: end, length: 0) {
            editor.selectedRange = NSRange(location: end, length: 0)
        }
    }
}

final class LauncherSearchFieldView: NSTextField {
    var onWindowChange: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?()
    }
}

/// 包装原生 NSTextField 作为搜索输入：保持白字无边框外观、单行输入、回车提交与外部文本同步。
struct LauncherSearchField: NSViewRepresentable {
    @Binding var text: String
    let focus: SearchFieldFocusController
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> LauncherSearchFieldView {
        let field = LauncherSearchFieldView()
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = .white
        field.font = .systemFont(ofSize: 13)
        field.maximumNumberOfLines = 1
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.cell?.lineBreakMode = .byTruncatingTail
        field.placeholderAttributedString = NSAttributedString(string: "搜索应用", attributes: [
            .foregroundColor: NSColor.white.withAlphaComponent(0.5),
            .font: NSFont.systemFont(ofSize: 13)
        ])
        field.stringValue = text
        field.delegate = context.coordinator
        field.setAccessibilityLabel("搜索应用")
        focus.attach(field)
        return field
    }

    func updateNSView(_ field: LauncherSearchFieldView, context: Context) {
        context.coordinator.parent = self
        focus.attach(field)
        context.coordinator.synchronize(text, to: field)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: LauncherSearchField

        init(_ parent: LauncherSearchField) {
            self.parent = parent
        }

        func synchronize(_ text: String, to field: NSTextField) {
            if let editor = field.currentEditor() as? NSTextView {
                guard editor.string != text else { return }
                editor.string = text
                editor.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            } else if field.stringValue != text {
                field.stringValue = text
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let value = field.stringValue
            if parent.text != value { parent.text = value }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            if command == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}
