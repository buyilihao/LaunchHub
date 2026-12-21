import Foundation

@main struct LayoutRepositoryChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw LayoutError.invalid(message) }
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let url = root.appendingPathComponent("layout.json")
        let repository = LayoutRepository(url: url)
        try check(try repository.load() == nil, "missing layout is a first launch")
        var original = Layout()
        original.order = ["/Applications/Original.app"]
        try repository.save(original)
        try check(try repository.load() == original, "saved layout must round trip")
        let originalBytes = try Data(contentsOf: url)
        try repository.backupBeforeImport()
        try repository.backupBeforeReorganize(original)
        try check(try Data(contentsOf: root.appendingPathComponent("layout.before-import.json")) == originalBytes,
                  "import backup preserves the exact previous file")
        let arrangedBackup = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: root.appendingPathComponent("layout.before-reorganize.json")))
        try check(arrangedBackup == original, "reorganization backup preserves the previous layout")

        let corrupt = Data("{broken layout".utf8)
        try corrupt.write(to: url)
        let protected = LayoutRepository(url: url)
        do { _ = try protected.load(); throw LayoutError.invalid("corrupt layout was accepted") }
        catch is DecodingError {}
        do { try protected.save(original); throw LayoutError.invalid("unreadable layout was overwritten") }
        catch LayoutError.invalid(let message) {
            try check(message.contains("已禁止覆盖"), "ordinary save must retain write protection")
        }
        var invalid = original
        invalid.columns = 0
        do { try protected.save(invalid, recovering: true); throw LayoutError.invalid("invalid recovery was accepted") }
        catch LayoutError.invalid(let message) {
            try check(message != "invalid recovery was accepted", message)
        }
        try check(!protected.canSave && (try Data(contentsOf: url)) == corrupt,
                  "failed recovery must keep both write protection and corrupt source intact")
        try protected.backupBeforeImport()
        try check(try Data(contentsOf: root.appendingPathComponent("layout.before-import.json")) == corrupt,
                  "recovery backup preserves the unreadable source for diagnosis")
        try protected.save(original, recovering: true)
        try check(protected.canSave && (try protected.load()) == original, "valid recovery releases write protection")
        var updated = original
        updated.hideNames.toggle()
        try protected.save(updated)
        try check(try protected.load() == updated, "ordinary saves work after recovery")

        let obstacle = root.appendingPathComponent("not-a-directory")
        try Data("occupied".utf8).write(to: obstacle)
        let blocked = LayoutRepository(url: obstacle.appendingPathComponent("layout.json"))
        do { try blocked.save(original); throw LayoutError.invalid("filesystem failure was swallowed") }
        catch is CocoaError {}
        try check(try Data(contentsOf: obstacle) == Data("occupied".utf8), "failed save must not replace unrelated data")
        print("PASS: layout round trip, exact backups, corrupt-file protection, failed/valid recovery and filesystem errors")
    }
}
