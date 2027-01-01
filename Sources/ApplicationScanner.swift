// 应用目录扫描器与变更批次模型，负责全量/增量枚举 .app 包及已保存的别名/引用入口。
// 统一路径规范化规则，处理悬空符号链接、离线卷和增量脏路径裁剪，减少多余文件系统遍历。
import Foundation
import Darwin

/// 无损变更批次：全量标记扩大枚举范围，同时累计保留变更路径，确保已知图标变更在有效快照提交前不丢失。
struct ApplicationSourceChanges: Equatable {
    let full: Bool
    var paths: Set<String>
    var invalidatesAllIcons = false
    static let complete = Self(full: true, paths: [])
    static let recovery = Self(full: true, paths: [], invalidatesAllIcons: true)
    static func changed(_ paths: Set<String>) -> Self { Self(full: false, paths: paths) }
    func merging(_ other: Self) -> Self {
        Self(full: full || other.full, paths: paths.union(other.paths), invalidatesAllIcons: invalidatesAllIcons || other.invalidatesAllIcons)
    }
}

/// 单次扫描提取出的单个应用元数据记录。
struct ApplicationScanRecord {
    let path: String
    let name: String
    let added: Date?
    let modified: Date?
    let searchText: String
    let isSystem: Bool
}

/// 单次扫描输出的增量或全量结果，包含更新记录、移除集合、需刷新图标集合及非致命错误。
struct ApplicationScanResult {
    var records: [String: ApplicationScanRecord] = [:]
    var removed = Set<String>()
    var invalidatedIcons = Set<String>()
    var errors: [String] = []
    /// 按来源根或导入入口聚合的诊断文本，供设置页常驻提示定位失效来源。
    var issues: [String: String] = [:]
    /// 本次扫描实际检查过的来源/入口键，用于增量扫描时清除已恢复的旧诊断。
    var checkedKeys = Set<String>()

    mutating func report(_ message: String, key: String) {
        errors.append(message)
        if let existing = issues[key] { issues[key] = existing + "\n" + message }
        else { issues[key] = message }
    }
}

enum ApplicationScanner {
    /// Foundation 对不存在的路径会保留 /private 等前缀；此处先解析其最近存在的祖先路径，
    /// 使删除事件仍能匹配已保存的应用 ID，且不要求被删除项仍存在。
    static func identityPath(_ path: String) -> String {
        var parent = URL(fileURLWithPath: SourceSelection.lexicalPath(path))
        var suffix: [String] = []
        while !FileManager.default.fileExists(atPath: parent.path), parent.path != "/" {
            suffix.append(parent.lastPathComponent)
            parent.deleteLastPathComponent()
        }
        var result = parent.standardizedFileURL.resolvingSymlinksInPath()
        for component in suffix.reversed() { result.appendPathComponent(component) }
        return result.path
    }

    /// 保留发生变更的目录项本身：仅规范化其父目录，确保重定向后的符号链接仍能匹配旧监听计划中的原链接位置。
    static func entryPath(_ path: String) -> String {
        let entry = URL(fileURLWithPath: SourceSelection.lexicalPath(path))
        guard entry.path != "/" else { return "/" }
        return URL(fileURLWithPath: identityPath(entry.deletingLastPathComponent().path)).appendingPathComponent(entry.lastPathComponent).path
    }

    private struct Scope: Hashable {
        let path: String
        let application: Bool
    }

    /// 按给定来源配置和变更批次执行全量或增量扫描，跳过当前应用自身并复用未改名条目的搜索文本。
    static func scan(configuration: ApplicationSourceConfiguration, changes: ApplicationSourceChanges,
                     previous: [String: (name: String, text: String)],
                     defaults: [String] = SourceSelection.defaultRoots,
                     excluding ownApplication: String = Bundle.main.bundlePath) -> ApplicationScanResult {
        let selection = SourceSelection(defaults: defaults, custom: configuration.sources, disabled: configuration.disabled)
        let roots = selection.enabledRoots
        let dirty = Set(changes.paths.map(identityPath))
        let dirtyForms = dirty.union(changes.paths.map(SourceSelection.lexicalPath))
        var scopes = Set<Scope>()
        var checkedKeys = Set<String>()
        for root in roots {
            if changes.full {
                scopes.insert(Scope(path: root, application: false))
                checkedKeys.insert(root)
                continue
            }
            for path in dirty {
                if SourceSelection.contains(path, path: root) {
                    scopes.insert(Scope(path: root, application: false))
                    checkedKeys.insert(root)
                } else if SourceSelection.contains(root, path: path) {
                    let relative = path.dropFirst(root.count).split(separator: "/")
                    // 父目录扫描不进入 .app 包内部或隐藏目录；单独配置的嵌套来源会在各自的迭代中处理，保持既有语义。
                    var candidate = URL(fileURLWithPath: root)
                    var application = false
                    var hidden = false
                    for component in relative {
                        if component.hasPrefix(".") { hidden = true; break }
                        candidate.appendPathComponent(String(component))
                        if component.lowercased().hasSuffix(".app") { application = true; break }
                    }
                    if !hidden {
                        scopes.insert(Scope(path: candidate.path, application: application))
                        checkedKeys.insert(root)
                    }
                }
            }
        }
        // 去重被更宽目录覆盖的冗余范围；但 .app 应用范围必须与包内显式配置的来源保持区分，不可误合并。
        scopes = Set(scopes.filter { scope in
            !scopes.contains { other in
                guard other.path != scope.path, !other.application, SourceSelection.contains(other.path, path: scope.path) else { return false }
                let route = scope.path.dropFirst(other.path.count).split(separator: "/")
                let traversed = scope.application ? Array(route.dropLast()) : route
                return !traversed.contains { $0.hasPrefix(".") || $0.lowercased().hasSuffix(".app") }
            }
        })
        var result = ApplicationScanResult()
        func affected(_ path: String) -> Bool {
            scopes.contains { $0.application ? $0.path == path : SourceSelection.contains($0.path, path: path) } ||
            dirtyForms.contains { SourceSelection.contains($0, path: path) || SourceSelection.contains(path, path: $0) }
        }
        if changes.full { result.removed = Set(previous.keys) }
        else {
            // 已有应用 ID 已采用扫描器的标准路径拼写；同时保留原始事件路径形式以匹配导入别名 ID，
            // 避免仅为路径比较而对未受影响的应用逐一调用 stat。
            result.removed = Set(previous.keys.filter { affected(SourceSelection.lexicalPath($0)) })
        }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .creationDateKey, .contentModificationDateKey]
        func sourceKey(for path: String) -> String {
            roots.filter { SourceSelection.contains($0, path: path) }.max { $0.count < $1.count } ?? path
        }
        func add(_ url: URL, path: String, key: String) {
            guard path != ownApplication, result.records[path] == nil else { return }
            do {
                let values = try url.resourceValues(forKeys: keys)
                let name = FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
                let text: String
                if let cached = previous[path], cached.name == name { text = cached.text }
                else {
                    let latin = name.applyingTransform(.toLatin, reverse: false)?.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current) ?? name
                    let initials = latin.split(separator: " ").compactMap(\.first).map(String.init).joined()
                    text = "\(name) \(url.deletingPathExtension().lastPathComponent) \(latin) \(latin.replacingOccurrences(of: " ", with: "")) \(initials)"
                }
                let isSystem = path.hasPrefix("/System/Applications/") || Bundle(url: url)?.bundleIdentifier?.hasPrefix("com.apple.") == true
                result.records[path] = ApplicationScanRecord(path: path, name: name, added: values.creationDate,
                    modified: values.contentModificationDate, searchText: text, isSystem: isSystem)
                if changes.invalidatesAllIcons || dirtyForms.contains(where: { SourceSelection.contains(path, path: $0) }) {
                    result.invalidatedIcons.insert(path)
                }
            } catch { result.report("\(path)：\(error.localizedDescription)", key: key) }
        }
        for scope in scopes {
            let url = URL(fileURLWithPath: scope.path)
            let key = sourceKey(for: scope.path)
            // URL 的 isDirectory 会将悬空符号链接视为普通 false；使用 stat 跟随链接目标，
            // 可为离线的自定义来源保留 ENOENT 诊断信息，而不是静默当作普通文件处理。
            var attributes = stat()
            guard stat(scope.path, &attributes) == 0 else {
                if errno == ENOENT {
                    if selection.isCustomRoot(scope.path) { result.report("应用来源不存在：\(scope.path)", key: key) }
                } else { result.report("\(scope.path)：\(String(cString: strerror(errno)))", key: key) }
                continue
            }
            if scope.application { add(url, path: identityPath(scope.path), key: key); continue }
            guard attributes.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else {
                if roots.contains(scope.path) { result.report("应用来源不是目录：\(scope.path)", key: key) }
                continue
            }
            guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles], errorHandler: { url, error in
                result.report("\(url.path)：\(error.localizedDescription)", key: key); return true
            }) else { result.report("无法读取：\(scope.path)", key: key); continue }
            for case let entry as URL in enumerator where entry.pathExtension.lowercased() == "app" {
                enumerator.skipDescendants()
                add(entry, path: identityPath(entry.path), key: key)
            }
        }
        for reference in configuration.references where result.records[reference] == nil {
            guard changes.full || affected(SourceSelection.lexicalPath(reference)) else { continue }
            checkedKeys.insert(reference)
            guard selection.allowsReferencedEntry(reference) else { continue }
            var attributes = stat()
            guard stat(reference, &attributes) == 0 else {
                // 指向离线应用的已保存符号链接当前无存活目标，但与缺失应用一致应保留其布局位置。
                if errno != ENOENT { result.report("\(reference)：\(String(cString: strerror(errno)))", key: reference) }
                continue
            }
            let url = URL(fileURLWithPath: reference)
            do {
                let values = try url.resourceValues(forKeys: [.isAliasFileKey, .isApplicationKey])
                guard values.isAliasFile == true || values.isApplication == true else {
                    result.report("导入入口不是应用或别名：\(reference)", key: reference); continue
                }
                add(url, path: reference, key: reference)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                // 缺失的启动入口继续保留既有布局位置。
            } catch { result.report("\(reference)：\(error.localizedDescription)", key: reference) }
        }
        result.removed.subtract(result.records.keys)
        result.checkedKeys = checkedKeys
        return result
    }
}
