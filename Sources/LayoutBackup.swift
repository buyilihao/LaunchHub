// 布局备份导入预处理器：校验备份并清理本机缺失的应用引用。

import Foundation

enum LayoutBackup {
    /// 导入属于一次性迁移：缺失的应用会被移除，而常规重新扫描会保留离线项，
    /// 以便可移除磁盘重新挂载时维持原有排布位置。
    static func preparedForImport(_ backup: Layout) throws -> Layout {
        var result = try backup.validated()
        let folderIDs = Set(result.folders.map(\.id))
        let paths = Set(result.order).subtracting(folderIDs)
            .union(result.folders.flatMap(\.apps)).union(result.hidden).union(result.aliases.keys)
        var missing = Set<String>()
        for path in paths.sorted() {
            if try !applicationExists(at: URL(fileURLWithPath: path)) { missing.insert(path) }
        }
        result.removeFromLayout(missing)
        result.hidden.subtract(missing)
        result.aliases = result.aliases.filter { !missing.contains($0.key) }
        let retained = Set(result.order).subtracting(Set(result.folders.map(\.id)))
            .union(result.folders.flatMap(\.apps)).union(result.hidden)
        result.lastOpened = result.lastOpened.filter { retained.contains($0.key) }
        return try result.validated()
    }

    /// 校验路径指向有效应用或指向应用的替身文件（不弹界面也不自动挂载卷）；仅文件缺失返回 false。
    private static func applicationExists(at url: URL) throws -> Bool {
        do {
            let values = try url.resourceValues(forKeys: [.isApplicationKey, .isAliasFileKey])
            if values.isAliasFile == true {
                let target = try URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting])
                let targetValues = try target.resourceValues(forKeys: [.isApplicationKey])
                guard targetValues.isApplication == true else {
                    throw LayoutError.invalid("备份中的别名未指向应用：\(url.path)")
                }
            } else if values.isApplication != true {
                throw LayoutError.invalid("备份中的路径不是应用：\(url.path)")
            }
            return true
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return false
        }
    }
}
