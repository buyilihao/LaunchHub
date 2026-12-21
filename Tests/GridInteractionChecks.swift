import AppKit

@main struct GridInteractionChecks {
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do {
            let paths = (0..<12).map { "/Applications/GridFixture\($0).app" }
            let apps = Dictionary(uniqueKeysWithValues: paths.map { ($0, Application(id: $0, name: $0, icon: NSImage(), searchText: $0)) })
            try geometry()
            try gatingAndPointer(paths: paths, apps: apps)
            try reorderMotion(paths: paths, apps: apps)
            try pageTailDrop(paths: paths, apps: apps)
            try folderExtraction(paths: paths, apps: apps)
            try folderLifecycle(paths: paths, apps: apps)
            try folderPresentation(paths: paths, apps: apps)
        } catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
}
