// 应用来源监听计划构建器：将启用目录、符号链接链与 Finder 别名（Bookmark）解析为最小可监控目录与链接集合。
// 提供事件过滤、拓扑变更检测及受影响引用反查能力，供 ApplicationSourceMonitor 决策增量更新或流重建。
import Foundation
import CoreServices
import Darwin

/// 从 Layout 提取的来源监听配置快照，用于判等决定是否重建监听计划或触发扫描。
struct ApplicationSourceConfiguration: Equatable {
    let sources: [String]
    let disabled: Set<String>
    let references: Set<String>

    init(layout: Layout) {
        sources = layout.sources
        disabled = layout.disabledSources
        references = Set((layout.order + layout.folders.flatMap(\.apps)).filter { $0.hasPrefix("/") })
    }
}

/// 来源重配置的结果：指示底层 FSEvents 流是否重启，以及是否需要附加扫描。
struct ApplicationSourceUpdate {
    let streamRestarted: Bool
    let scan: ApplicationSourceChanges?
}

private enum ApplicationSourcePathComponent {
    case ordinary, missing
    case link(String)
}

/// 完整的监听计划：记录规范化目标、实际监听的最近存在目录、需单独监控的符号链接及离线别名集合。
struct ApplicationSourceWatchPlan: Equatable {
    let targets: Set<String>
    let directories: [String]
    let links: [String]
    let unavailableAliases: Set<String>
    private let referencedTargets: Set<String>
    private let targetsByReference: [String: Set<String>]
    private let topologyPaths: Set<String>
    private let unavailableTargets: Set<String>

    private struct BuilderState {
        var targets = Set<String>()
        var referencedTargets = Set<String>()
        var links = Set<String>()
        var unavailableAliases = Set<String>()
        var inspectedComponents: [String: ApplicationSourcePathComponent] = [:]
        var targetsByReference: [String: Set<String>] = [:]
        var topologyPaths = Set<String>()
        var unavailableTargets = Set<String>()

        /// 逐级展开路径并记录沿途符号链接与缺失段，返回最终规范化目标路径。
        mutating func retainLinkChanges(_ original: String) throws -> String {
            var pending = SourceSelection.lexicalPath(original).split(separator: "/").map(String.init)
            var prefix = URL(fileURLWithPath: "/")
            var followed = 0
            // URL.resolvingSymlinksInPath 无法解析悬空链接；用 lstat 读取链接自身并保留其目标路径，
            // 可在链接不变而缺失目标恢复时自动感知变化。
            while !pending.isEmpty {
                let component = pending.removeFirst()
                if component == "." { continue }
                if component == ".." { prefix.deleteLastPathComponent(); continue }
                let entry = prefix.appendingPathComponent(component)
                let value = try inspectComponent(at: entry.path)
                switch value {
                case .ordinary:
                    prefix = entry
                case .missing:
                    prefix = entry
                    // 中间缺失路径段也必须保留：即便后续出现 .. 离开该目录，
                    // 原链接要重新生效仍以该中间目录恢复为前提。
                    let missing = ApplicationScanner.identityPath(entry.path)
                    targets.insert(missing)
                    topologyPaths.insert(missing)
                    unavailableTargets.insert(missing)
                case .link(let destination):
                    followed += 1
                    guard followed <= Int(MAXSYMLINKS) else {
                        throw LayoutError.invalid("来源链接循环或超过系统允许的链接层数：\(original)")
                    }
                    links.insert(entry.path)
                    if destination.hasPrefix("/") { prefix = URL(fileURLWithPath: "/") }
                    // 遇到符号链接需先展开再处理后续的 ..，纯词法折叠会错误指向链接本身而非目标的父目录。
                    pending = destination.split(separator: "/").map(String.init) + pending
                }
            }
            return ApplicationScanner.identityPath(prefix.path)
        }

        private mutating func inspectComponent(at path: String) throws -> ApplicationSourcePathComponent {
            if let cached = inspectedComponents[path] { return cached }
            var attributes = stat()
            let value: ApplicationSourcePathComponent
            if lstat(path, &attributes) == 0 {
                if attributes.st_mode & mode_t(S_IFMT) == mode_t(S_IFLNK) {
                    do { value = .link(try FileManager.default.destinationOfSymbolicLink(atPath: path)) }
                    catch { throw LayoutError.invalid("无法读取来源链接 \(path)：\(error.localizedDescription)") }
                } else {
                    value = .ordinary
                }
            } else if errno == ENOENT {
                value = .missing
            } else {
                throw LayoutError.invalid("无法检查来源路径 \(path)：\(String(cString: strerror(errno)))")
            }
            inspectedComponents[path] = value
            return value
        }

        /// 解析 Finder 别名目标并纳入监听；若目标离线，则退回读取 Bookmark 保存的目标路径。
        mutating func registerAliasTarget(for reference: String, url: URL, sourceTargets: Set<String>) throws {
            let targetPath: String?
            do {
                let target = try URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])
                targetPath = try retainLinkChanges(target.path)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                // 已有布局会保留离线别名作为启动入口，目标缺失不得阻断其他应用的监听。
                // 借助 Bookmark 保存的路径，即使未触发卷挂载也能感知目标恢复，同时继续监听别名文件本身。
                unavailableAliases.insert(reference)
                do {
                    let bookmark = try URL.bookmarkData(withContentsOf: url)
                    if let savedPath = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path {
                        guard savedPath.hasPrefix("/") else {
                            throw LayoutError.invalid("别名保存的目标路径不是绝对路径：\(reference)")
                        }
                        targetPath = try retainLinkChanges(savedPath)
                    } else {
                        // 按 NSURL 文档，Bookmark 可能省略所请求的属性；已保留的别名监听与卷挂载通知仍可触发恢复。
                        targetPath = nil
                    }
                } catch { throw LayoutError.invalid("无法读取离线别名 \(reference)：\(error.localizedDescription)") }
            } catch { throw LayoutError.invalid("无法监控别名目标 \(reference)：\(error.localizedDescription)") }

            if let targetPath {
                referencedTargets.insert(targetPath)
                targetsByReference[reference, default: []].insert(targetPath)
                topologyPaths.insert(targetPath)
                if unavailableAliases.contains(reference) { unavailableTargets.insert(targetPath) }
                if !sourceTargets.contains(where: { SourceSelection.contains($0, path: targetPath) }) {
                    targets.insert(targetPath)
                }
            }
        }
    }

    init(configuration: ApplicationSourceConfiguration, defaults: [String] = SourceSelection.defaultRoots) throws {
        let selection = SourceSelection(defaults: defaults, custom: configuration.sources, disabled: configuration.disabled)
        var state = BuilderState()

        for root in defaults + configuration.sources.filter({ !configuration.disabled.contains($0) }) {
            let path = try state.retainLinkChanges(root)
            state.targets.insert(path)
            state.topologyPaths.insert(path)
        }
        let sourceTargets = state.targets

        for reference in configuration.references where selection.allowsReferencedEntry(reference) {
            let path = try state.retainLinkChanges(reference)
            state.referencedTargets.insert(path)
            state.targetsByReference[reference] = [path]
            state.topologyPaths.insert(SourceSelection.lexicalPath(reference))
            state.topologyPaths.insert(path)
            if !sourceTargets.contains(where: { SourceSelection.contains($0, path: path) }) {
                state.targets.insert(path)
            }
            let url = URL(fileURLWithPath: reference)
            let isAlias: Bool
            do {
                isAlias = try url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile == true
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                // 离线引用保留原有布局位置，通过监听其最近存在的祖先目录来检测后续恢复。
                continue
            } catch { throw LayoutError.invalid("无法监控导入入口 \(reference)：\(error.localizedDescription)") }
            if isAlias {
                try state.registerAliasTarget(for: reference, url: url, sourceTargets: sourceTargets)
            }
        }

        let directories = try Set(state.targets.map(Self.nearestExistingDirectory(for:)))
        self.targets = state.targets
        self.directories = directories.sorted()
        self.links = state.links.sorted()
        self.unavailableAliases = state.unavailableAliases
        self.referencedTargets = state.referencedTargets
        self.targetsByReference = state.targetsByReference
        self.topologyPaths = state.topologyPaths
        self.unavailableTargets = state.unavailableTargets
    }

    /// 向上回溯查找目标路径最近存在的目录，作为 FSEvents 监听根。
    private static func nearestExistingDirectory(for target: String) throws -> String {
        var directory = URL(fileURLWithPath: target)
        while true {
            do {
                let values = try directory.resourceValues(forKeys: [.isDirectoryKey])
                if values.isDirectory == true { return directory.path }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                // 不可用来源需要监听其存活的祖先目录。
            } catch { throw LayoutError.invalid("无法监控应用来源 \(target)：\(error.localizedDescription)") }
            let parent = directory.deletingLastPathComponent()
            guard parent.path != directory.path else { throw LayoutError.invalid("应用来源没有可监控的父目录：\(target)") }
            directory = parent
        }
    }

    /// 判断某条 FSEvents 事件是否落在监听关注范围内，过滤应用包外无关普通文件噪音。
    func includesEvent(at path: String, flags: FSEventStreamEventFlags) -> Bool {
        guard targets.contains(where: { SourceSelection.contains($0, path: path) || SourceSelection.contains(path, path: $0) }) else { return false }
        let leafFlags = FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile | kFSEventStreamEventFlagItemIsSymlink)
        if flags & leafFlags != 0 {
            if topologyChanged(at: path) { return true }
            let inApplication = path.split(separator: "/").contains { $0.lowercased().hasSuffix(".app") }
            return inApplication || referencedTargets.contains { SourceSelection.contains($0, path: path) || SourceSelection.contains(path, path: $0) }
        }
        // 目录级与合并事件可能引入或移除整棵子树，直接放行。
        return true
    }

    /// 判断路径变更是否触及监听拓扑（根目录、符号链接、别名目标或缺失段恢复），决定是否刷新计划。
    func topologyChanged(at path: String) -> Bool {
        topologyPaths.contains { SourceSelection.contains(path, path: $0) } ||
        unavailableTargets.contains { SourceSelection.contains($0, path: path) }
    }

    /// 根据发生变更的路径集合反查可能受影响的已保存引用入口。
    func affectedReferences(paths: Set<String>) -> Set<String> {
        Set(targetsByReference.compactMap { reference, targets in
            targets.contains { target in paths.contains { SourceSelection.contains(target, path: $0) || SourceSelection.contains($0, path: target) } } ? reference : nil
        })
    }
}
