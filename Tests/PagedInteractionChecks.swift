import AppKit

/// Exercise native hit targets in the hosted SwiftUI tree, including animated transitions.
@main struct PagedInteractionChecks {
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do {
            let fixture = PagedInteractionFixture(root: URL(fileURLWithPath: CommandLine.arguments[1]))
            defer { fixture.close() }
            try emptySearchLayout(fixture)
            if CommandLine.arguments.contains("--empty-search") { return }
            try hidePreservesPage(fixture)
            if CommandLine.arguments.contains("--hide-page") { return }
            try nativeLayerMotion()
            try backgroundAfterSettings(fixture)
            try navigation(fixture)
            try marquee(fixture)
            try pageTailDrop(fixture)
            try folderDrops(fixture)
            try folderPaging(fixture)
            try folderReopenOrigin(fixture)
            try folderPanelLayout()
            print("PASS: root/folder paging, interrupted page reversals, native icon and uninstall targets, stable marquee publication, selection, return to first page, hover-to-page tail drop and stable folder targets")
        } catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
}
