import AppKit
import CoreServices
import Combine

extension ApplicationSourceChecks {
    @MainActor static func scanChecks(_ root: URL) async throws {
        let source = root.appendingPathComponent("scan-source")
        try application(at: source.appendingPathComponent("First.app"))
        let store = Store(stateURL: root.appendingPathComponent("scan-layout.json"))
        store.layout.sources = [source.path]
        var scans = 0; var preparation = 0; var firstCompletionHadApps = false
        let observer = store.$scanning.dropFirst().sink {
            if $0 { scans += 1 }
            else if scans == 1 { firstCompletionHadApps = !store.apps.isEmpty }
        }
        defer { observer.cancel() }
        store.prepareApplicationScan = { preparation += 1; return nil }
        store.scan()
        let late = source.appendingPathComponent("Late.app")
        try application(at: late)
        store.scan(); store.scan()
        try await wait("扫描中事件合并") { !store.scanning }
        try check(scans == 2 && preparation == 4 && store.apps[late.path] != nil, "扫描中多个请求合并为一次后续扫描且不能漏新应用")
        try check(firstCompletionHadApps, "稳定来源下有待处理事件也必须先发布本轮结果，不能持续饿死展示")
        store.prepareApplicationScan = { throw LayoutError.invalid("fixture watch failed") }
        store.scan()
        try check(scans == 2 && store.error == nil && store.sourceIssues.contains(where: { $0.contains("fixture watch failed") }) && !store.scanning,
                  "监听失败只进入设置页常驻提示，不开启扫描也不弹全局错误")
        store.prepareApplicationScan = { preparation += 1; return nil }
        store.scan()
        try await wait("监听恢复后清除常驻提示") { scans == 3 && !store.scanning }
        try check(store.error == nil && store.sourceIssues.isEmpty, "成功重新配置监听后应清除监听故障提示")

        let missingSource = root.appendingPathComponent("missing-source")
        store.layout.sources = [missingSource.path]
        var reconnects = 0
        store.onSourceReconnect = { reconnects += 1; store.scan() }
        store.scan()
        try await wait("失效来源扫描完成") { scans == 4 && !store.scanning }
        try check(store.error == nil && store.sourceIssue(for: missingSource.path)?.contains(missingSource.path) == true &&
                  store.otherSourceIssues.isEmpty && !store.sourceAvailable(missingSource.path),
                  "失效来源应记录为设置页常驻诊断而不是全局模态错误")
        try FileManager.default.createDirectory(at: missingSource, withIntermediateDirectories: true)
        store.reconnectSources()
        try await wait("重新连接来源后清除诊断") { scans == 5 && !store.scanning }
        try check(reconnects == 1 && store.sourceIssues.isEmpty && store.sourceAvailable(missingSource.path),
                  "重新连接按钮应触发重扫并清除已恢复来源的警告")
    }
    static func scannerChecks(_ root: URL) throws {
        let source = root.appendingPathComponent("scopes-source")
        let otherSource = root.appendingPathComponent("scopes-other")
        let first = source.appendingPathComponent("Group/First.app")
        let second = source.appendingPathComponent("Second.app")
        let other = otherSource.appendingPathComponent("Other.app")
        let container = source.appendingPathComponent("Container.app")
        let nestedSource = container.appendingPathComponent("Contents/Tools")
        let nested = nestedSource.appendingPathComponent("Nested.app")
        let hiddenSource = source.appendingPathComponent(".Hidden")
        let hidden = hiddenSource.appendingPathComponent("Hidden.app")
        for app in [first, second, other, container, nested, hidden] { try application(at: app) }
        var layout = Layout(); layout.sources = [source.path, otherSource.path, container.path, nestedSource.path, hiddenSource.path]
        let config = ApplicationSourceConfiguration(layout: layout)
        let full = ApplicationScanner.scan(configuration: config, changes: .complete, previous: [:], defaults: [])
        try check(full.errors.isEmpty && full.records.count == 6, "完整扫描保留显式.app根与隐藏目录来源")
        let previous = full.records.mapValues { (name: $0.name, text: $0.searchText) }
        let content = first.appendingPathComponent("Contents/Info.plist").path
        let changed = ApplicationScanner.scan(configuration: config, changes: .changed([content]), previous: previous, defaults: [])
        try check(Set(changed.records.keys) == [first.path] && changed.invalidatedIcons == [first.path] && changed.removed.isEmpty,
                  "包内事件只读取并失效对应app，其他来源不参与")
        let nestedChange = ApplicationScanner.scan(configuration: config, changes: .changed([nested.appendingPathComponent("Contents/Info.plist").path]), previous: previous, defaults: [])
        try check(Set(nestedChange.records.keys) == [container.path, nested.path], "嵌套来源与所属应用包都接收内部变更")
        let packageContent = ApplicationScanner.scan(configuration: config, changes: .changed([container.appendingPathComponent("Contents/.hidden-resource").path]), previous: previous, defaults: [])
        try check(Set(packageContent.records.keys) == [container.path] && packageContent.removed.isEmpty,
                  "包内隐藏资源仍更新所属应用，不能移除独立嵌套来源的未变应用")
        let packageRoot = ApplicationScanner.scan(configuration: config, changes: .changed([container.path]), previous: previous, defaults: [])
        try check(Set(packageRoot.records.keys) == [container.path, nested.path], "同路径的应用自身与显式来源内容都必须读取")
        try FileManager.default.removeItem(at: first.deletingLastPathComponent())
        let removed = ApplicationScanner.scan(configuration: config, changes: .changed([first.deletingLastPathComponent().path]), previous: previous, defaults: [])
        try check(removed.records.isEmpty && removed.removed == [first.path] && removed.errors.isEmpty,
                  "目录删除仅移除对应应用，不触及其他来源")
        let moved = source.appendingPathComponent("Renamed.app")
        try FileManager.default.moveItem(at: second, to: moved)
        let renamed = ApplicationScanner.scan(configuration: config, changes: .changed([second.path, moved.path]), previous: previous, defaults: [])
        try check(Set(renamed.records.keys) == [moved.path] && renamed.removed == [second.path], "改名合并旧路径删除和新路径发现")
        let completeDirty = ApplicationSourceChanges.complete.merging(.changed([moved.path]))
        let complete = ApplicationScanner.scan(configuration: config, changes: completeDirty, previous: previous, defaults: [])
        try check(complete.invalidatedIcons == [moved.path], "完整请求合并脏路径不能丢失图标失效")
        let invalid = root.appendingPathComponent("invalid-launch-entry")
        try Data("ordinary".utf8).write(to: invalid)
        layout.order = [invalid.path]
        let failure = ApplicationScanner.scan(configuration: ApplicationSourceConfiguration(layout: layout), changes: .changed([invalid.path]), previous: [:], defaults: [])
        try check(failure.records.isEmpty && failure.errors.contains(where: { $0.contains("不是应用或别名") }), "无效导入入口必须保留错误语义")
    }
    @MainActor static func incrementalChecks(_ root: URL) async throws {
        let source = root.appendingPathComponent("incremental-source")
        let first = source.appendingPathComponent("First.app")
        let second = source.appendingPathComponent("Second.app")
        let third = source.appendingPathComponent("Third.app")
        try application(at: first); try application(at: second)
        let store = Store(stateURL: root.appendingPathComponent("incremental-layout.json"))
        store.layout.sources = [source.path]; store.layout.order = [first.path, second.path]
        let untouched = NSImage(size: NSSize(width: 16, height: 16))
        store.apps = [first.path: Application(id: first.path, name: "First", icon: NSImage(size: NSSize(width: 16, height: 16)), added: nil, searchText: "First"),
                      second.path: Application(id: second.path, name: "Second", icon: untouched, added: nil, searchText: "Second")]
        var scans = 0; var untouchedAtFirstCommit = false
        let observer = store.$scanning.dropFirst().sink { scanning in
            if scanning { scans += 1 }
            else if scans == 1 { untouchedAtFirstCommit = store.apps[second.path]?.icon === untouched }
        }
        defer { observer.cancel() }
        store.scan(changes: .changed([first.appendingPathComponent("Contents/Info.plist").path]))
        try FileManager.default.removeItem(at: second)
        try application(at: third)
        store.scan(changes: .changed([second.path])); store.scan(changes: .changed([third.path]))
        try await wait("增量dirty集合合并") { !store.scanning }
        try check(scans == 2 && untouchedAtFirstCommit && store.apps[first.path]?.iconRevision == 1,
                  "未受影响app保留图标身份，已变app明确递增修订，连续事件只补一轮")
        try check(store.apps[second.path] == nil && store.apps[third.path] != nil && store.layout.order.contains(second.path),
                  "增量删除和添加合并，离线布局位置保留")
        let replacement = root.appendingPathComponent("replacement-source")
        let fourth = replacement.appendingPathComponent("Fourth.app")
        try application(at: fourth)
        store.scan(changes: .changed([first.path]))
        store.layout.sources.append(replacement.path); store.layout.disabledSources = [source.path]
        store.scan(changes: .changed([fourth.path]))
        try await wait("扫描中切换来源") { !store.scanning }
        try check(store.apps[first.path] == nil && store.apps[third.path] == nil && store.apps[fourth.path] != nil,
                  "旧增量结果不能覆盖新来源选择")
    }
}
