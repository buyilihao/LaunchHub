// 原生应用重命名编辑器（NSTextField 封装）与多语言拉丁转写/首字母搜索索引缓存。
// 提供符合 AppKit 交互习惯的内联重命名体验，并按当前 Locale 增量同步别名搜索文本。
import AppKit
import SwiftUI

/// 使用原生 NSTextField，完整保留全选、回车提交、Esc 取消与失焦提交等编辑行为。
struct AppNameEditor: NSViewRepresentable {
    let name: String
    var label: String = "应用显示名称"
    var fontSize: CGFloat = 13
    let onFinish: (String?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onFinish) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: name)
        field.font = .systemFont(ofSize: fontSize, weight: .medium)
        field.alignment = .center
        field.bezelStyle = .roundedBezel
        field.delegate = context.coordinator
        field.setAccessibilityLabel(label)
        // selectText 同时会将文本框设为 first responder；若再显式调用焦点切换会提前结束首次编辑会话并误触发提交。
        DispatchQueue.main.async { field.selectText(nil) }
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {}
    final class Coordinator: NSObject, NSTextFieldDelegate {
        let onFinish: (String?) -> Void
        var finished = false
        init(_ onFinish: @escaping (String?) -> Void) { self.onFinish = onFinish }
        func finish(_ value: String?) {
            // 幂等防重：避免回车/Esc 提交后紧随的失焦通知重复触发 onFinish。
            guard !finished else { return }; finished = true
            DispatchQueue.main.async { self.onFinish(value) }
        }
        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            finish(field.stringValue)
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            if command == #selector(NSResponder.cancelOperation(_:)) { finish(nil); return true }
            if command == #selector(NSResponder.insertNewline(_:)) { finish(control.stringValue); return true }
            return false
        }
    }
}

/// 生成包含原文、无音标拉丁转写、去空格串及词首字母的复合检索文本。
enum NameSearch {
    static func text(_ name: String, locale: Locale = .current) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false)?.folding(options: .diacriticInsensitive, locale: locale) ?? name
        let initials = latin.split(separator: " ").compactMap(\.first).map(String.init).joined()
        return "\(name) \(latin) \(latin.replacingOccurrences(of: " ", with: "")) \(initials)"
    }
}

/// 缓存自定义别名的搜索文本，在 Locale 切换或别名增删改时自动失效重建。
struct NameSearchCache {
    private struct Entry {
        let name: String
        let text: String
    }
    private var locale: Locale?
    private var entries: [String: Entry] = [:]

    /// 可见应用投影同时依赖当前 Locale 的匹配与排序规则，切换 Locale 时清空缓存并返回是否变化。
    @discardableResult mutating func useLocale(_ value: Locale) -> Bool {
        guard locale != value else { return false }
        locale = value
        entries.removeAll(keepingCapacity: true)
        return true
    }
    mutating func synchronize(aliases: [String: String], applicationIDs: Set<String>, locale: Locale,
                             transform: (String, Locale) -> String = NameSearch.text) {
        useLocale(locale)
        entries = entries.filter { applicationIDs.contains($0.key) && aliases[$0.key] == $0.value.name }
        for (id, name) in aliases where applicationIDs.contains(id) && entries[id] == nil {
            entries[id] = Entry(name: name, text: transform(name, locale))
        }
    }
    func text(for id: String) -> String? { entries[id]?.text }
}
