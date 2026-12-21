// 单个已发现应用的数据模型，承载路径标识、显示名、光栅化图标、搜索文本及图标失效校验元数据。
import AppKit

/// 启动台中的应用条目；判等时对 NSImage 使用引用相等（===），避免昂贵的像素级对比。
struct Application: Identifiable, Equatable {
    var id: String
    var name: String
    var icon: NSImage
    var added: Date?
    var searchText: String
    var iconModified: Date? = nil
    var iconRevision: UInt64 = 0
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.added == rhs.added &&
        lhs.searchText == rhs.searchText && lhs.iconModified == rhs.iconModified &&
        lhs.iconRevision == rhs.iconRevision && lhs.icon === rhs.icon
    }
}
