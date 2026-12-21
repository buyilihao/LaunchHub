import Foundation

@main struct SourceSelectionChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw LayoutError.invalid(message) }
    }
    static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    static func run() throws {
        let root = "/Volumes/ExternalApps"
        var layout = Layout(); layout.sources = [root]; layout.disabledSources = [root]
        layout.order = [root + "/One.app"]
        let encoded = try JSONEncoder().encode(layout.validated())
        try check(try JSONDecoder().decode(Layout.self, from: encoded).validated() == layout, "来源停用状态必须持久保存")
        var legacy = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        legacy.removeValue(forKey: "disabledSources")
        let decoded = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: legacy))
        try check(decoded.disabledSources.isEmpty && decoded.sources == [root], "旧布局继续启用已有来源")
        var bad = legacy; bad["disabledSources"] = NSNull()
        do { _ = try JSONDecoder().decode(Layout.self, from: JSONSerialization.data(withJSONObject: bad)); throw TestFailure.acceptedNull }
        catch TestFailure.acceptedNull { throw LayoutError.invalid("显式 null 不能当作旧字段缺失") }
        catch {}
        var invalid = layout; invalid.disabledSources.insert("/absent")
        do { _ = try invalid.validated(); throw TestFailure.acceptedUnknown }
        catch TestFailure.acceptedUnknown { throw LayoutError.invalid("停用集合必须属于来源列表") }
        catch {}
        let selection = SourceSelection(defaults: ["/Applications"], custom: [root], disabled: [root])
        try check(selection.enabledRoots == ["/Applications"], "停用来源不枚举")
        try check(!selection.allowsReferencedEntry(root + "/One.app"), "保存的旧位置不能绕过停用")
        try check(selection.allowsReferencedEntry(root + "Extra/One.app"), "目录匹配必须有路径边界")
        try check(selection.allowsReferencedEntry("/elsewhere/Alias"), "独立导入别名继续可用")
        let overlap = SourceSelection(defaults: ["/Applications"], custom: ["/Applications/Tools"], disabled: ["/Applications/Tools"])
        try check(overlap.allowsReferencedEntry("/Applications/Tools/One.app"), "启用的父来源仍贡献其应用")
        let child = SourceSelection(defaults: [], custom: [root, root + "/Tools"], disabled: [root])
        try check(child.allowsReferencedEntry(root + "/Tools/One.app") && !child.allowsReferencedEntry(root + "/One.app"), "独立启用子来源")
        let duplicate = SourceSelection(defaults: ["/Applications"], custom: ["/Applications", "/Applications/Tools", "/Applications/Tools/../Tools"], disabled: [])
        try check(duplicate.enabledRoots == ["/Applications", "/Applications/Tools"], "来源只按相同规范路径去重，保留独立子来源")
        layout.reconcile([])
        try check(layout.order == [root + "/One.app"], "停用不删除排列，重新启用后可以恢复")
        print("PASS: source enable-state persistence/migration, strict invalid-state rejection, excluded saved entries, overlapping roots and preserved layout")
    }
    enum TestFailure: Error { case acceptedNull, acceptedUnknown }
}
