// 文件夹图标缓存（@MainActor）：基于前 9 个可见成员图标的指纹缓存合成九宫格缩略图。

import AppKit

/// 缓存文件夹九宫格合成图标，仅在成员顺序或图标修改时间/修订号/实例变更时重新渲染。
@MainActor final class FolderArtworkCache {
    private struct FolderArtwork {
        struct Member: Equatable {
            let id: String
            let modified: Date?
            let revision: UInt64
            weak var image: NSImage?
            static func == (lhs: Self, rhs: Self) -> Bool {
                lhs.id == rhs.id && lhs.modified == rhs.modified && lhs.revision == rhs.revision && lhs.image === rhs.image
            }
        }
        let members: [Member]
        let image: NSImage
    }
    private var folderImages: [String: FolderArtwork] = [:]
    /// 移除已不存在的文件夹缓存条目，防止布局变更后残留内存。
    func retain(_ folders: [Folder]) {
        let remaining = Set(folders.map(\.id))
        folderImages = folderImages.filter { remaining.contains($0.key) }
    }
    /// 文件夹预览的前 9 个未隐藏且已扫描到的成员，供缓存位图与液态玻璃实时图块共用。
    static func previewApplications(_ id: String, layout: Layout, apps: [String: Application]) -> [Application] {
        let members = layout.folders.first { $0.id == id }?.apps ?? []
        return Array(members.lazy.filter { !layout.hidden.contains($0) }.compactMap { apps[$0] }.prefix(9))
    }
    /// 获取或生成文件夹合成图标，取文件夹内前 9 个未隐藏且已扫描到的应用图标。
    func image(_ id: String, layout: Layout, apps: [String: Application]) -> NSImage {
        let preview = Self.previewApplications(id, layout: layout, apps: apps)
            .map { FolderArtwork.Member(id: $0.id, modified: $0.iconModified, revision: $0.iconRevision, image: $0.icon) }
        if let cached = folderImages[id], cached.members == preview { return cached.image }
        let image = AppArtwork.folder(icons: preview.map(\.image))
        folderImages[id] = FolderArtwork(members: preview, image: image)
        return image
    }
}
