import AppKit
import CoreServices
import Combine

extension ApplicationSourceChecks {
    @MainActor static func danglingSourceChecks(_ root: URL) async throws {
        let area = root.appendingPathComponent("dangling-sources")
        let links = area.appendingPathComponent("links")
        let targets = area.appendingPathComponent("targets")
        let firstLink = links.appendingPathComponent("Retargeted")
        let secondLink = links.appendingPathComponent("Restored")
        let chain = links.appendingPathComponent("Chain")
        let missingFirst = targets.appendingPathComponent("MissingFirst")
        let missingSecond = targets.appendingPathComponent("MissingSecond")
        let replacement = area.appendingPathComponent("replacement")
        let replacementApp = replacement.appendingPathComponent("Replacement.app")
        try FileManager.default.createDirectory(at: links, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: targets, withIntermediateDirectories: true)
        try application(at: replacementApp)
        try FileManager.default.createSymbolicLink(atPath: firstLink.path, withDestinationPath: "../targets/MissingFirst")
        try FileManager.default.createSymbolicLink(atPath: secondLink.path, withDestinationPath: "Chain")
        try FileManager.default.createSymbolicLink(atPath: chain.path, withDestinationPath: "../targets/MissingSecond")
        var layout = Layout(); layout.sources = [firstLink.path, secondLink.path]
        let config = ApplicationSourceConfiguration(layout: layout)
        let plan = try ApplicationSourceWatchPlan(configuration: config, defaults: [])
        let linkNames = Set(plan.links.map { URL(fileURLWithPath: $0).lastPathComponent })
        try check(linkNames.isSuperset(of: ["Retargeted", "Restored", "Chain"]), "断链自身和中间链接都必须保留inode监听")
        try check(plan.targets.contains(ApplicationScanner.identityPath(missingFirst.path)) && plan.targets.contains(ApplicationScanner.identityPath(missingSecond.path)),
                  "断链必须保留缺失目标路径")
        try check(!plan.directories.contains("/") && plan.directories == [ApplicationScanner.identityPath(targets.path)],
                  "只监听目标最近存活祖先，不能扩大到系统根或链接自身")
        let bridge = links.appendingPathComponent("Bridge")
        let bridgeSource = links.appendingPathComponent("BridgeSource")
        let external = area.appendingPathComponent("external")
        try FileManager.default.createDirectory(at: external.appendingPathComponent("deep"), withIntermediateDirectories: true)
        try application(at: external.appendingPathComponent("apps/Bridge.app"))
        try FileManager.default.createSymbolicLink(atPath: bridge.path, withDestinationPath: "../external/deep")
        try FileManager.default.createSymbolicLink(atPath: bridgeSource.path, withDestinationPath: "Bridge/../apps")
        var bridgeLayout = Layout(); bridgeLayout.sources = [bridgeSource.path]
        let bridgePlan = try ApplicationSourceWatchPlan(configuration: ApplicationSourceConfiguration(layout: bridgeLayout), defaults: [])
        try check(bridgePlan.targets.contains(SourceSelection.canonicalPath(bridgeSource.path)) &&
                  bridgePlan.links.contains(where: { URL(fileURLWithPath: $0).lastPathComponent == "Bridge" }),
                  "目标中的symlink必须先解析再处理..，与系统真实路径一致")
        let offlineEntry = links.appendingPathComponent("Offline.app")
        try FileManager.default.createSymbolicLink(at: offlineEntry, withDestinationURL: targets.appendingPathComponent("Offline.app"))
        var offlineLayout = Layout(); offlineLayout.order = [offlineEntry.path]
        let offlineResult = ApplicationScanner.scan(configuration: ApplicationSourceConfiguration(layout: offlineLayout), changes: .complete,
            previous: [offlineEntry.path: (name: "Offline", text: "Offline")], defaults: [])
        try check(offlineResult.records.isEmpty && offlineResult.errors.isEmpty && offlineResult.removed == [offlineEntry.path],
                  "导入的断链入口应按既有离线语义保留布局位置，不误报无效应用")
        let initial = ApplicationScanner.scan(configuration: config, changes: .complete, previous: [:], defaults: [])
        try check(initial.records.isEmpty && initial.errors.count == 2, "离线来源扫描必须保留明确诊断")
        var records: [String: ApplicationScanRecord] = [:]
        var scanErrors = initial.errors
        var errors: [String] = []
        var changes = 0; var monitor: ApplicationSourceMonitor!
        monitor = ApplicationSourceMonitor(defaults: [], changed: { dirty in
            changes += 1
            do {
                _ = try monitor.configure(config)
                let result = ApplicationScanner.scan(configuration: config, changes: dirty,
                    previous: records.mapValues { (name: $0.name, text: $0.searchText) }, defaults: [])
                scanErrors = result.errors
                for path in result.removed { records.removeValue(forKey: path) }
                records.merge(result.records) { _, new in new }
            } catch { errors.append(error.localizedDescription) }
        }, failure: { errors.append($0) })
        defer { monitor.stop() }
        try monitor.configure(config)
        try await Task.sleep(for: .milliseconds(700))
        try FileManager.default.removeItem(at: firstLink)
        try FileManager.default.createSymbolicLink(at: firstLink, withDestinationURL: replacement)
        try await wait("启动时断链改指到有效来源") { records[replacementApp.path] != nil }
        try check(scanErrors.count == 1 && scanErrors[0].contains(secondLink.path), "未恢复来源的诊断不能被其他来源恢复掩盖")
        let returned = missingSecond.appendingPathComponent("Returned.app")
        try application(at: returned)
        try await wait("保持链接不变而原目标恢复") { records[returned.path] != nil }
        try check(scanErrors.isEmpty, "恢复目标的增量扫描应成功")
        try check(try FileManager.default.destinationOfSymbolicLink(atPath: secondLink.path) == "Chain" &&
                  FileManager.default.destinationOfSymbolicLink(atPath: chain.path) == "../targets/MissingSecond",
                  "目标恢复测试不得通过改动链接触发")
        try await Task.sleep(for: .milliseconds(700))
        let beforeRemoval = changes
        try FileManager.default.removeItem(at: firstLink)
        try await wait("来源链接删除后重新监听父目录") { changes > beforeRemoval && records[replacementApp.path] == nil }
        try FileManager.default.createSymbolicLink(at: firstLink, withDestinationURL: replacement)
        try await wait("来源链接延迟重建") { records[replacementApp.path] != nil }
        try check(errors.isEmpty && scanErrors.isEmpty, "断链恢复不能产生监听或扫描错误：\(errors + scanErrors)")
    }
}
