import Foundation

@main struct BackupChecks {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        func app(_ name: String) throws -> String {
            let url = root.appendingPathComponent(name + ".app")
            let contents = url.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": "local.backup-test.\(name)", "CFBundlePackageType": "APPL", "CFBundleName": name]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
            return url.path
        }
        let a = try app("A"), b = try app("B"), c = try app("C")
        let absent = root.appendingPathComponent("Missing.app").path
        let absentMember = root.appendingPathComponent("MissingMember.app").path
        let absentHidden = root.appendingPathComponent("MissingHidden.app").path
        let folder = Folder(id: "work", name: "工作", apps: [a, absentMember, b], pageStarts: [absentMember])
        let emptyAfterImport = Folder(id: "empty", name: "不再可用", apps: [absentHidden])
        var backup = Layout()
        backup.order = [absent, folder.id, emptyAfterImport.id, c]
        backup.pageStarts = [emptyAfterImport.id]
        backup.folders = [folder, emptyAfterImport]
        backup.hidden = [b, absentHidden]
        backup.aliases = [a: "工作软件", absent: "缺失软件"]
        backup.lastOpened = [a: Date(timeIntervalSince1970: 42), absent: Date()]
        backup.iconSize = 88; backup.columns = 5
        let file = root.appendingPathComponent("backup.json")
        try JSONEncoder().encode(backup).write(to: file)
        let decoded = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: file))
        let imported = try LayoutBackup.preparedForImport(decoded)
        precondition(imported.order == [folder.id, c], "缺失应用和空组删除，保留根页顺序")
        precondition(imported.folders == [Folder(id: "work", name: "工作", apps: [a, b], pageStarts: [b])], "保留分组ID、名称、成员顺序及缺失页首后的分页")
        precondition(imported.pageStarts == [c], "空组位于页首时，后续应用保留在该页")
        precondition(imported.hidden == [b] && imported.aliases == [a: "工作软件"], "清理缺失应用元数据，保留已安装应用隐藏和别名")
        precondition(imported.lastOpened == [a: Date(timeIntervalSince1970: 42)])
        precondition(imported.iconSize == 88 && imported.columns == 5, "保留设置")
        let repeated = try LayoutBackup.preparedForImport(imported)
        precondition(repeated == imported, "再次导入不改变结构")
        let original = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: file))
        precondition(original == backup, "导入不改写原备份")
        var offline = backup; offline.reconcile([a, b, c])
        precondition(offline == backup, "普通扫描仍保留暂时离线应用")
        var allMissing = Layout(); allMissing.order = [absent]
        let empty = try LayoutBackup.preparedForImport(allMissing)
        precondition(empty.order.isEmpty, "全部缺失也能导入空布局")
        var invalid = backup; invalid.order.append(absent)
        do { _ = try LayoutBackup.preparedForImport(invalid); fatalError("不得通过删除缺失应用掩盖损坏备份") }
        catch LayoutError.invalid { }
        let text = root.appendingPathComponent("not-an-app.txt")
        try Data("not an application".utf8).write(to: text)
        var wrongType = Layout(); wrongType.order = [text.path]
        do { _ = try LayoutBackup.preparedForImport(wrongType); fatalError("非应用文件应报错，不得静默忽略") }
        catch LayoutError.invalid { }
        print("PASS: backup round-trip, missing root/member apps, folder/page preservation, empty groups, metadata cleanup, invalid input rejection and offline-scan isolation")
    }
}
