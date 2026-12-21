import AppKit
import CoreServices
import Combine

extension ApplicationSourceChecks {
    @MainActor static func offlineAliasChecks(_ root: URL) async throws {
        let source = root.appendingPathComponent("offline-source")
        let target = root.appendingPathComponent("offline-target/Offline.app")
        let reference = root.appendingPathComponent("offline-alias/Offline alias")
        let mountedTarget = root.appendingPathComponent("mount-target/Remounted.app")
        let mountedReference = root.appendingPathComponent("offline-alias/Mounted alias")
        let other = source.appendingPathComponent("Available.app")
        try application(at: other); try application(at: target); try application(at: mountedTarget)
        try FileManager.default.createDirectory(at: reference.deletingLastPathComponent(), withIntermediateDirectories: true)
        try alias(at: reference, to: target, includesSavedPath: true)
        try alias(at: mountedReference, to: mountedTarget)
        try FileManager.default.removeItem(at: target); try FileManager.default.removeItem(at: mountedTarget)
        let store = Store(stateURL: root.appendingPathComponent("offline-layout.json"))
        store.layout.sources = [source.path]; store.layout.order = [reference.path, mountedReference.path]
        var changes = 0; var failures: [String] = []
        let monitor = ApplicationSourceMonitor(defaults: [], changed: { [weak store] dirty in changes += 1; store?.scan(changes: dirty) }, failure: { failures.append($0) })
        defer { monitor.stop() }
        store.prepareApplicationScan = { try monitor.configure(ApplicationSourceConfiguration(layout: store.layout), knownApplications: Set(store.apps.keys)).scan }
        let offline = try ApplicationSourceWatchPlan(configuration: ApplicationSourceConfiguration(layout: store.layout), defaults: [])
        try check(offline.unavailableAliases == [reference.path, mountedReference.path], "明确缺失的alias目标保留离线状态")
        for reference in [reference, mountedReference] {
            let bookmark = try URL.bookmarkData(withContentsOf: reference)
            guard let savedPath = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path else {
                throw LayoutError.invalid("测试别名未包含预期的保存路径")
            }
            // Canonicalize its existing ancestor, retaining the missing suffix;
            // the recreation below separately verifies real FSEvents recovery.
            try check(offline.targets.contains(ApplicationScanner.identityPath(savedPath)), "离线别名使用bookmark保存路径监控恢复")
        }
        store.scan()
        try await wait("离线alias不阻断其他应用扫描") { !store.scanning }
        try check(store.apps[SourceSelection.canonicalPath(other.path)] != nil && store.apps[reference.path] != nil && store.apps[mountedReference.path] != nil,
                  "其他应用和仍存在的alias入口都应保留")
        try check(store.error == nil && failures.isEmpty, "缺失目标不能变成全局扫描失败")
        let added = source.appendingPathComponent("AddedWhileOffline.app")
        try application(at: added)
        try await wait("离线目标期间的其他应用更新") { store.apps[SourceSelection.canonicalPath(added.path)] != nil && !store.scanning }
        let before = changes
        try application(at: target)
        try await wait("离线alias目标恢复") { changes > before && !store.scanning }
        let recovered = try ApplicationSourceWatchPlan(configuration: ApplicationSourceConfiguration(layout: store.layout), defaults: [])
        try check(recovered.unavailableAliases == [mountedReference.path], "有保存路径的alias目标恢复后应重新进入正常监听")
        // Workspace volume notifications invoke the same invalidation before a
        // scan; exercise it without mounting or changing any real user volume.
        try application(at: mountedTarget)
        monitor.invalidateRoots(); store.scan()
        try await wait("卷恢复后重新配置") { !store.scanning }
        let remounted = try ApplicationSourceWatchPlan(configuration: ApplicationSourceConfiguration(layout: store.layout), defaults: [])
        try check(remounted.unavailableAliases.isEmpty, "挂载恢复应重新解析离线alias")
        try await Task.sleep(for: .milliseconds(700))
        let restored = changes
        let aliasBefore = store.apps[mountedReference.path]!
        let otherBefore = store.apps[SourceSelection.canonicalPath(other.path)]!
        try Data("restored".utf8).write(to: mountedTarget.appendingPathComponent("Contents/after-restore"))
        try await wait("恢复目标的后续变更") { changes > restored && !store.scanning }
        let aliasAfter = store.apps[mountedReference.path]!
        try check(aliasAfter.iconModified == aliasBefore.iconModified && aliasAfter.iconRevision > aliasBefore.iconRevision,
                  "alias自身mtime不变时，目标内容变化仍递增alias图标修订")
        try check(store.apps[otherBefore.id] == otherBefore, "真实alias目标事件必须保留无关app和图标身份")
        try check(store.error == nil && failures.isEmpty, "恢复过程不应产生错误")
    }}
