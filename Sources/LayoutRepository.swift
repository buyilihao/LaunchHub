// 布局文件磁盘仓库：管理 layout.json 的原子读写、初始加载失败后的写保护以及操作前快照备份。

import Foundation

/// 管理磁盘读写，并在初始加载失败后启用写保护，避免覆盖损坏或无法解析的布局文件。
final class LayoutRepository {
    let url: URL
    private(set) var canSave = true

    init(url: URL) { self.url = url }

    /// 读取并校验布局文件；文件不存在返回 nil，解析或校验失败则关闭写入权限。
    func load() throws -> Layout? {
        do {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url)).validated()
        } catch {
            canSave = false
            throw error
        }
    }

    /// 校验候选布局后原子写入磁盘；仅当 recovering 为 true（如导入备份）时允许解除写保护。
    func save(_ candidate: Layout, recovering: Bool = false) throws {
        guard canSave || recovering else { throw LayoutError.invalid("原布局文件读取失败，已禁止覆盖。请修复文件或导入有效备份。") }
        _ = try candidate.validated()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(candidate).write(to: url, options: .atomic)
        if recovering { canSave = true }
    }

    func backupBeforeImport() throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try Data(contentsOf: url).write(to: url.deletingLastPathComponent().appendingPathComponent("layout.before-import.json"), options: .atomic)
        }
    }

    func backupBeforeReorganize(_ layout: Layout) throws {
        try JSONEncoder().encode(layout).write(to: url.deletingLastPathComponent().appendingPathComponent("layout.before-reorganize.json"), options: .atomic)
    }
}
