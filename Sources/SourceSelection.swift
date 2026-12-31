// 应用来源目录选择与路径包含判定规则，统一管理默认目录、自定义目录与禁用目录的规范化关系。
import Foundation

/// 维护启用的扫描根目录、禁用目录与自定义目录集合，并提供路径规范化与层级包含判定。
struct SourceSelection {
    let enabledRoots: [String]
    private let disabledRoots: [String]
    private let customRoots: Set<String>

    static var defaultRoots: [String] {
        ["/Applications", "/System/Applications", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path, "/Users/Shared/Applications"]
    }

    static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// 仅做词法折叠（消除 . 与 ..），不访问文件系统，适用于离线或已删除路径的规范比较。
    static func lexicalPath(_ path: String) -> String {
        var components: [Substring] = []
        for component in URL(fileURLWithPath: path).path.split(separator: "/") {
            if component == "." { continue }
            if component == ".." { if !components.isEmpty { components.removeLast() } }
            else { components.append(component) }
        }
        return "/" + components.joined(separator: "/")
    }

    static func contains(_ root: String, path: String) -> Bool {
        root == "/" || path == root || path.hasPrefix(root + "/")
    }

    init(defaults: [String], custom: [String], disabled: Set<String>) {
        var seen = Set<String>()
        // 仅对指向同一文件系统位置的路径去重；子目录可能是刻意配置的包内来源，不可被父目录枚举覆盖剔除。
        enabledRoots = (defaults + custom.filter { !disabled.contains($0) }).map(Self.canonicalPath).filter { seen.insert($0).inserted }
        disabledRoots = custom.filter { disabled.contains($0) }.map(Self.canonicalPath)
        customRoots = Set(custom.map(Self.canonicalPath))
    }

    func isCustomRoot(_ path: String) -> Bool { customRoots.contains(path) }

    /// 已保存的位置不能绕过已禁用来源独立引入应用；但若同时位于某个启用来源的重叠范围内，仍正常放行。
    func allowsReferencedEntry(_ path: String) -> Bool {
        let path = Self.canonicalPath(path)
        return !disabledRoots.contains { Self.contains($0, path: path) } || enabledRoots.contains { Self.contains($0, path: path) }
    }
}
