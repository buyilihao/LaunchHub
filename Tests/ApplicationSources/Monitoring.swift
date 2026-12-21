import AppKit
import CoreServices
import Combine

extension ApplicationSourceChecks {
    @MainActor static func monitorChecks(_ root: URL) async throws {
        let source = root.appendingPathComponent("source")
        let aliases = root.appendingPathComponent("aliases")
        let first = root.appendingPathComponent("targets/First.app")
        let second = root.appendingPathComponent("targets/Second.app")
        let reference = aliases.appendingPathComponent("Imported alias")
        let linkedSource = root.appendingPathComponent("links/Source")
        let firstLinked = root.appendingPathComponent("linked-first")
        let secondLinked = root.appendingPathComponent("linked-second")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: aliases, withIntermediateDirectories: true)
        for directory in [linkedSource.deletingLastPathComponent(), firstLinked, secondLinked] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(at: linkedSource, withDestinationURL: firstLinked)
        try application(at: first); try application(at: second); try alias(at: reference, to: first)
        var layout = Layout(); layout.sources = [source.path, linkedSource.path]; layout.order = [reference.path]
        var config = ApplicationSourceConfiguration(layout: layout)
        let plan = try ApplicationSourceWatchPlan(configuration: config, defaults: [])
        try check(!plan.directories.contains("/") && !plan.targets.contains("/var"), "符号链接不能扩大为系统根目录递归监听")
        var changes = 0; var failures: [String] = []; var monitor: ApplicationSourceMonitor!
        var lastChanges: ApplicationSourceChanges?
        monitor = ApplicationSourceMonitor(defaults: [], changed: { dirty in
            changes += 1
            lastChanges = dirty
            do { try monitor.configure(config) } catch { failures.append(error.localizedDescription) }
        }, failure: { failures.append($0) })
        defer { monitor.stop() }
        try check(try monitor.configure(config).streamRestarted, "首次监控必须先启动")
        try check(try !monitor.configure(config).streamRestarted, "不变配置不应重建流")
        try await Task.sleep(for: .milliseconds(700))
        var before = changes
        let created = source.appendingPathComponent("Nested/Created.app")
        try application(at: created)
        try await wait("来源中新增应用") { changes > before }
        try await Task.sleep(for: .milliseconds(700))
        let discoveryStream = monitor.streamRevision
        layout.order.append(created.path); config = ApplicationSourceConfiguration(layout: layout)
        let discovered = try monitor.configure(config, knownApplications: [created.path])
        try check(discovered.scan == nil && !discovered.streamRestarted && monitor.streamRevision == discoveryStream,
                  "已发现应用进入布局不能重开相同监听或再触发扫描")
        before = changes
        try readSource(source)
        _ = NSWorkspace.shared.icon(forFile: created.path)
        try await Task.sleep(for: .milliseconds(1000))
        try check(changes == before, "只读枚举和图标读取不能形成扫描事件循环")
        try Data("unrelated".utf8).write(to: aliases.appendingPathComponent("Unrelated.txt"))
        try await Task.sleep(for: .milliseconds(700))
        try check(changes == before, "引用所在父目录的无关文件不能触发扫描")
        try Data("unrelated".utf8).write(to: source.appendingPathComponent("Unrelated.txt"))
        try await Task.sleep(for: .milliseconds(700))
        try check(changes == before, "来源中的普通文件写入不能触发扫描")
        let contentPlan = monitor.planRevision; let contentStream = monitor.streamRevision
        try Data("first".utf8).write(to: first.appendingPathComponent("Contents/change"))
        try await wait("导入别名目标变化") { changes > before }
        try await Task.sleep(for: .milliseconds(700))
        try check(monitor.planRevision == contentPlan && monitor.streamRevision == contentStream,
                  "普通应用内容事件复用计划与物理监听")
        try check(lastChanges?.full == false && lastChanges?.paths.contains(reference.path) == true,
                  "别名目标内容事件必须携带alias入口的增量失效")
        before = changes
        try alias(at: reference, to: second)
        try await wait("别名改指") { changes > before }
        try await Task.sleep(for: .milliseconds(700))
        before = changes
        try Data("second".utf8).write(to: second.appendingPathComponent("Contents/change"))
        try await wait("别名新目标变化") { changes > before }
        try await Task.sleep(for: .milliseconds(700))
        before = changes
        try FileManager.default.removeItem(at: linkedSource)
        try FileManager.default.createSymbolicLink(at: linkedSource, withDestinationURL: secondLinked)
        try await wait("符号链接来源改指") { changes > before }
        try await Task.sleep(for: .milliseconds(700))
        before = changes
        try application(at: secondLinked.appendingPathComponent("Linked.app"))
        try await wait("符号链接新目标中的应用") { changes > before }
        try await Task.sleep(for: .milliseconds(700))
        before = changes
        try FileManager.default.moveItem(at: source, to: root.appendingPathComponent("source-away"))
        try await wait("来源被移走") { changes > before }
        try await Task.sleep(for: .milliseconds(700))
        before = changes
        try application(at: source.appendingPathComponent("Returned.app"))
        try await wait("离线来源恢复") { changes > before }
        try await Task.sleep(for: .milliseconds(700))
        before = changes
        layout.disabledSources = [source.path]; config = ApplicationSourceConfiguration(layout: layout)
        try check(try monitor.configure(config).scan?.full == true, "停用来源必须更新监控范围")
        try application(at: source.appendingPathComponent("Disabled.app"))
        try await Task.sleep(for: .milliseconds(700))
        try check(changes == before, "停用来源不应继续触发扫描")
        for flag in [kFSEventStreamEventFlagMustScanSubDirs, kFSEventStreamEventFlagUserDropped,
                     kFSEventStreamEventFlagKernelDropped, kFSEventStreamEventFlagRootChanged,
                     kFSEventStreamEventFlagEventIdsWrapped] {
            before = changes
            monitor.receive(paths: ["/unrelated"], flags: [FSEventStreamEventFlags(flag)])
            try check(changes == before + 1, "FSEvents 丢失/根变化必须完整重扫")
            try check(lastChanges?.full == true && lastChanges?.invalidatesAllIcons == true,
                      "事件丢失时完整恢复不能保留未知的旧图标")
        }
        try check(failures.isEmpty, "真实监听和恢复不能失败：\(failures)")
        monitor.receive(paths: [], flags: [0])
        try check(failures.count == 1, "不完整事件必须明确报告失败")
    }
}
