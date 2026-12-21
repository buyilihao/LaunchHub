import AppKit
import CoreServices
import Combine

extension ApplicationSourceChecks {
    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw LayoutError.invalid(message) }
    }
    @MainActor static func wait(_ message: String, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(8)
        while !condition() {
            guard Date() < deadline else { throw LayoutError.invalid("等待文件事件超时：\(message)") }
            try await Task.sleep(for: .milliseconds(40))
        }
    }
    static func application(at url: URL) throws {
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundlePackageType": "APPL", "CFBundleName": url.deletingPathExtension().lastPathComponent,
                                   "CFBundleIdentifier": "local.back2launch.source-check." + UUID().uuidString]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
    }
    static func alias(at url: URL, to target: URL, includesSavedPath: Bool = false) throws {
        let bookmark = try target.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: includesSavedPath ? [.pathKey] : nil, relativeTo: nil)
        try URL.writeBookmarkData(bookmark, to: url)
    }
    static func readSource(_ source: URL) throws {
        let enumerator = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey])!
        for case let url as URL in enumerator {
            _ = try url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            _ = FileManager.default.displayName(atPath: url.path)
        }
    }
}
