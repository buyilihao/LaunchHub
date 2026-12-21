import AppKit

@main struct UninstallDialogChecks {
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
        let file = root.appendingPathComponent("fixture-data")
        try Data("fixture".utf8).write(to: file)
        let item = UninstallItem(url: file, category: .cache, identity: try FileIdentity.read(file).0,
                                 bytes: 7, note: nil, selectedByDefault: true)
        let scan = UninstallScan(application: root.appendingPathComponent("Fixture.app"), name: "Fixture",
                                 aliasOnly: false, items: [item], issues: [])
        let store = Store(stateURL: root.appendingPathComponent("layout.json"))
        store.uninstallRequest = UninstallRequest(id: scan.application.path)
        let session = UninstallSession()
        session.result = scan; session.scanning = false; session.selected = [file.path]
        session.remove(store: store)
        try check(session.message?.contains("窗口不可用") == true && !session.confirming && !session.removing,
                  "无可用宿主时应明确报错，不能创建被遮挡的独立弹窗")
        let launcher = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 800, height: 650),
                                styleMask: [.titled], backing: .buffered, defer: false)
        let preview = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 450),
                               styleMask: [.titled], backing: .buffered, defer: false)
        store.dialogWindow = launcher
        launcher.makeKeyAndOrderFront(nil)
        defer {
            if let confirmation = preview.attachedSheet { preview.endSheet(confirmation, returnCode: .alertSecondButtonReturn) }
            if launcher.attachedSheet != nil { launcher.endSheet(preview) }
            preview.orderOut(nil); launcher.orderOut(nil)
        }
        func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }
        launcher.beginSheet(preview); settle()
        for level in [NSWindow.Level.normal, NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)] {
            launcher.level = level; settle()
            try check(try store.dialogHost() === preview, "卸载确认应使用当前最上层清单窗口")
            session.remove(store: store); settle()
            guard let confirmation = preview.attachedSheet else { throw LayoutError.invalid("确认框未挂到卸载清单") }
            try check(launcher.attachedSheet === preview && confirmation.sheetParent === preview && confirmation.isVisible,
                      "确认框应显示在清单之上，保持启动台—清单—确认框层级")
            try check(confirmation.level.rawValue >= preview.level.rawValue && session.confirming && !session.removing,
                      "高层级启动台不能遮住确认框，确认前不能执行卸载")
            session.remove(store: store)
            try check(preview.attachedSheet === confirmation && confirmation.attachedSheet == nil, "重复点击不能叠加确认框")
            preview.endSheet(confirmation, returnCode: .alertSecondButtonReturn); settle()
            try check(!session.confirming && !session.removing && session.message == nil && store.uninstallRequest != nil,
                      "取消确认后应恢复清单且不退出卸载预览")
            try check(try Data(contentsOf: file) == Data("fixture".utf8), "取消不得修改任何文件")
        }
        session.remove(store: store); settle()
        guard let confirmation = preview.attachedSheet else { throw LayoutError.invalid("无法再次打开确认框") }
        // Keep the original inode alive so the replacement necessarily has a
        // different identity. Acceptance must report the real executor error.
        try FileManager.default.moveItem(at: file, to: root.appendingPathComponent("original-fixture"))
        try Data("replacement".utf8).write(to: file)
        session.selected = [] // The confirmation owns a snapshot of its selection.
        preview.endSheet(confirmation, returnCode: .alertFirstButtonReturn)
        let deadline = Date().addingTimeInterval(5)
        repeat { settle() } while (session.confirming || session.removing) && Date() < deadline
        try check(!session.confirming && !session.removing && session.message?.contains("文件已被替换") == true,
                  "确认回调必须执行已确认的选择，并保留真实失败原因")
        try check(try Data(contentsOf: file) == Data("replacement".utf8) && store.uninstallRequest != nil,
                  "执行失败后保留文件和卸载清单")
        // Exercise the complete accepted path against the real Dock parser and
        // Trash service, using only a unique task-owned application bundle.
        let fm = FileManager.default
        let app = root.appendingPathComponent("Back2Launch-Uninstall-\(UUID().uuidString).app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "local.back2launch.uninstall-fixture", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        let trash = try fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: app, create: false)
            .appendingPathComponent(app.lastPathComponent, isDirectory: true)
        try check(!fm.fileExists(atPath: trash.path), "临时测试应用不能与已有废纸篓项目重名")
        defer {
            if fm.fileExists(atPath: trash.path) {
                do { try fm.moveItem(at: trash, to: app) }
                catch {
                    FileHandle.standardError.write(Data("FAIL: 无法恢复测试产物 \(trash.path)：\(error.localizedDescription)\n".utf8))
                    exit(1)
                }
            }
        }
        let locations = try UninstallLocations(home: root.appendingPathComponent("home"), sharedLibrary: root.appendingPathComponent("shared"),
            userCache: root.appendingPathComponent("cache"), userTemporary: root.appendingPathComponent("temporary"))
        let appScan = try UninstallScanner(locations: locations).scan(app)
        try check(appScan.items.count == 1 && appScan.issues.isEmpty, "临时应用扫描应只包含自身")
        try check(appScan.items[0].id == app.path, "测试应用路径必须与扫描结果一致：\(app.path) / \(appScan.items[0].id)")
        let dockBefore = try DockIntegration.readApplicationLists()
        store.layout.order = [app.path]
        store.uninstallRequest = UninstallRequest(id: app.path)
        session.result = appScan; session.selected = [app.path]
        session.remove(store: store); settle()
        guard let accepted = preview.attachedSheet else { throw LayoutError.invalid("临时应用卸载确认未显示") }
        preview.endSheet(accepted, returnCode: .alertFirstButtonReturn)
        let completionDeadline = Date().addingTimeInterval(10)
        repeat { settle() } while (session.confirming || session.removing) && Date() < completionDeadline
        try check(!session.confirming && !session.removing && session.message == nil && store.uninstallRequest == nil,
                  "真实卸载流程未成功：\(session.message ?? "仍在处理")")
        try check(!fm.fileExists(atPath: app.path) && fm.fileExists(atPath: trash.path) && !store.layout.order.contains(app.path),
                  "成功后应用移到废纸篓并从启动台移除")
        try check(NSDictionary(dictionary: dockBefore).isEqual(to: try DockIntegration.readApplicationLists()),
                  "测试应用未固定到程序坞，卸载不能修改真实程序坞")
        try fm.moveItem(at: trash, to: app)
        print("PASS: normal/elevated nested confirmation, duplicate prevention, cancellation, missing host, selection snapshot and executor failure")
        print("PASS: accepted uninstall with live Dock preflight, real Trash move, launcher cleanup and fixture restoration")
    }
}
