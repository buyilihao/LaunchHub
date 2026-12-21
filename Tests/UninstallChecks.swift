import Foundation
@main struct UninstallChecks {
    static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    static func run() throws {
        let fm = FileManager.default
        if let liveIndex = CommandLine.arguments.firstIndex(of: "--live") {
            let targetPath = CommandLine.arguments.indices.contains(liveIndex + 1)
                ? CommandLine.arguments[liveIndex + 1]
                : "/System/Applications/Calculator.app"
            let targetURL = URL(fileURLWithPath: targetPath)
            let result = try UninstallScanner(locations: UninstallLocations()).scan(targetURL)
            print("\(targetURL.lastPathComponent) read-only scan: \(result.items.count) candidates, \(result.issues.count) reported issues")
            for item in result.items { print("\(item.category.rawValue): \(item.url.path) [\(item.bytes.map(String.init) ?? "unknown") bytes]") }
            for issue in result.issues { print("ISSUE: \(issue)") }
            return
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).standardizedFileURL
        let app = root.appendingPathComponent("Example.app", isDirectory: true)
        let home = root.appendingPathComponent("home"), shared = root.appendingPathComponent("shared")
        let cache = root.appendingPathComponent("cache"), temporary = root.appendingPathComponent("temporary")
        func file(_ url: URL, _ text: String) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try file(app.appendingPathComponent("Contents/Info.plist"), """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.back2launchpad.uninstall</string><key>CFBundleName</key><string>Example</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
        """)
        let id = "test.back2launchpad.uninstall"
        let preference = home.appendingPathComponent("Library/Preferences/\(id).plist")
        let appCache = home.appendingPathComponent("Library/Caches/\(id)")
        let unrelated = home.appendingPathComponent("Library/Caches/\(id).unrelated/data")
        let namedSupport = home.appendingPathComponent("Library/Application Support/Example/data")
        let outside = root.appendingPathComponent("outside/keep")
        try file(preference, "fixture preferences")
        try file(appCache.appendingPathComponent("cache"), "fixture cache")
        try file(unrelated, "do not include")
        try file(namedSupport, "review ownership")
        try file(outside, "outside linked data")
        try fm.createSymbolicLink(at: appCache.appendingPathComponent("external"), withDestinationURL: outside.deletingLastPathComponent())
        let locations = try UninstallLocations(home: home, sharedLibrary: shared, userCache: cache, userTemporary: temporary)
        let scanner = UninstallScanner(locations: locations)
        let scan = try scanner.scan(app)
        guard scan.items.contains(where: { $0.id == preference.path && $0.selectedByDefault }) else {
            throw LayoutError.invalid("Expected selected preference: \(preference.absoluteString); candidates=\(scan.items.map { ($0.url.absoluteString, $0.selectedByDefault, $0.note ?? "") }); issues=\(scan.issues); alias=\(scan.aliasOnly)")
        }
        precondition(scan.items.contains { $0.id == namedSupport.deletingLastPathComponent().path && !$0.selectedByDefault })
        precondition(!scan.items.contains { $0.id.contains("unrelated") })
        precondition(scan.issues.isEmpty, "没有应用组声明且路径可读的样本不应产生扫描错误")
        let alias = root.appendingPathComponent("Example alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: app)
        let aliasScan = try scanner.scan(alias)
        precondition(aliasScan.aliasOnly && aliasScan.items.count == 1 && aliasScan.items[0].id == alias.path)
        let item = scan.items.first { $0.id == preference.path }!
        // Replacing a candidate must invalidate the preview, even when its path is unchanged.
        try fm.moveItem(at: preference, to: preference.appendingPathExtension("old"))
        try file(preference, "replacement")
        do { _ = try UninstallExecutor.moveToTrash([item.id], scan: scan); fatalError("应拒绝预览后被替换的文件") } catch LayoutError.invalid { }
        do { _ = try UninstallExecutor.moveToTrash([outside.path], scan: scan); fatalError("应拒绝非扫描路径") } catch LayoutError.invalid { }
        let current = try scanner.scan(app)
        let outcome = try UninstallExecutor.moveToTrash([appCache.path], scan: current)
        guard outcome.failures.isEmpty, outcome.moved.count == 1, let trash = outcome.moved.first?.trash else { throw LayoutError.invalid("真实废纸篓移动未成功：\(outcome.failures)") }
        // Only this exact task-created fixture is touched in the Trash, and is restored immediately.
        try fm.moveItem(at: trash, to: appCache)
        precondition(fm.fileExists(atPath: outside.path) && fm.fileExists(atPath: unrelated.path) && fm.fileExists(atPath: app.path))
        let restored = try String(contentsOf: appCache.appendingPathComponent("cache"), encoding: .utf8)
        precondition(restored == "fixture cache")
        var cleanupCalls = 0
        var dataOnly = outcome
        UninstallExecutor.finishDockCleanup(&dataOnly, application: app) { _ in cleanupCalls += 1 }
        precondition(cleanupCalls == 0, "只清理缓存不得移除 Dock 图标")
        var failedApplication = UninstallOutcome(failures: ["应用移到废纸篓失败"])
        UninstallExecutor.finishDockCleanup(&failedApplication, application: app) { _ in cleanupCalls += 1 }
        precondition(cleanupCalls == 0 && failedApplication.failures.count == 1, "卸载失败保留 Dock 图标与失败结果")
        let appTrash = root.appendingPathComponent("Trash/Example.app")
        var success = UninstallOutcome(moved: [.init(original: app, trash: appTrash)])
        UninstallExecutor.finishDockCleanup(&success, application: app) { destination in
            precondition(destination == appTrash); cleanupCalls += 1
        }
        precondition(cleanupCalls == 1 && success.failures.isEmpty, "仅应用确认移除后清理 Dock")
        UninstallExecutor.finishDockCleanup(&success, application: app) { _ in throw LayoutError.invalid("Dock write denied") }
        precondition(success.moved.count == 1 && success.failures.count == 1 && success.failures[0].contains("Dock write denied"), "Dock 清理失败保留部分成功与可诊断错误，不宣称完整成功")
        print("PASS: exact bundle matching, optional name matches, no prefix collision, symlink boundaries, alias-only scan, valid empty group entitlement, stale/foreign selection rejection, real Trash move and restoration")
        print("PASS: Dock cleanup only after application move, data-only/failed uninstall isolation, partial-failure diagnostics")
    }
}
