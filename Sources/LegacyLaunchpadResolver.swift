// 旧版启动台应用条目解析器：优先按 Bundle ID 匹配已扫描应用与系统注册应用，其次按唯一显示名称回退。

import AppKit

struct LegacyLaunchpadAppResolver {
    private let byBundleID: [String: [String]]
    private let byName: [String: [String]]
    private let urlsForBundleIdentifier: (String) -> [URL]
    private let isApplication: (URL) -> Bool

    init(apps: [String: Application],
         urlsForBundleIdentifier: @escaping (String) -> [URL] = { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0) },
         isApplication: @escaping (URL) -> Bool = { Self.defaultIsApplication($0) }) {
        var bundleIDs: [String: [String]] = [:]
        var names: [String: [String]] = [:]
        for path in apps.keys.sorted() {
            let url = URL(fileURLWithPath: path)
            let bundle = Bundle(url: url)
            let displayName = apps[path]?.name ?? FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
            for key in Self.nameKeys(
                values: [displayName, url.deletingPathExtension().lastPathComponent,
                         bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String,
                         bundle?.localizedInfoDictionary?["CFBundleName"] as? String,
                         bundle?.infoDictionary?["CFBundleDisplayName"] as? String,
                         bundle?.infoDictionary?["CFBundleName"] as? String].compactMap { $0 }) {
                names[key, default: []].append(path)
            }
            if let identifier = bundle?.bundleIdentifier, !Self.normalizedID(identifier).isEmpty {
                bundleIDs[Self.normalizedID(identifier), default: []].append(path)
            }
        }
        byBundleID = bundleIDs
        byName = names
        self.urlsForBundleIdentifier = urlsForBundleIdentifier
        self.isApplication = isApplication
    }

    func resolve(_ app: LegacyLaunchpadApp) -> String? {
        let bundleID = Self.normalizedID(app.bundleID)
        if !bundleID.isEmpty {
            if let best = Self.preferred(byBundleID[bundleID] ?? []) { return best }
            let registered = urlsForBundleIdentifier(app.bundleID).map(\.path).filter { isApplication(URL(fileURLWithPath: $0)) }
            if let best = Self.preferred(registered) { return best }
        }
        let title = Self.normalizedName(app.title)
        guard !title.isEmpty, let matches = byName[title], matches.count == 1 else { return nil }
        return matches[0]
    }

    private static func nameKeys(values: [String]) -> Set<String> {
        Set(values.map(normalizedName).filter { !$0.isEmpty })
    }

    private static func normalizedID(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func normalizedName(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    private static func preferred(_ paths: [String]) -> String? {
        Set(paths).min { lhs, rhs in
            let leftDepth = lhs.split(separator: "/").count
            let rightDepth = rhs.split(separator: "/").count
            if leftDepth != rightDepth { return leftDepth < rightDepth }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
    }

    private static func defaultIsApplication(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isApplicationKey]).isApplication) == true
    }
}
