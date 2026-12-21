// 图块渲染快照与文件夹菜单等值状态：作为 LauncherTile 的不可变输入驱动 SwiftUI Equatable 剪枝。
// 刻意排除几何 preference 及其他图块的悬停/焦点变化，防止无关刷新重建图块内容闭包。

import AppKit

/// 移动文件夹成员或修改文件夹分页不会改变“移动到”目标菜单；
/// 直接持有文件夹数组并仅按 id 与 name 判等，避免为每个图块重复分配投影数组。
struct FolderMenuState: Equatable {
    let folders: [Folder]
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.folders.elementsEqual(rhs.folders) { $0.id == $1.id && $0.name == $1.name }
    }
}

/// 汇集图块图标、内联编辑、无障碍信息与右键菜单所需的全部渲染字段。
/// 刻意不包含几何 preference 以及其他图块的悬停/焦点变化，避免重建此图块捕获的内容闭包。
struct TileRenderState: Equatable {
    let id: String
    let app: Application?
    let artwork: ObjectIdentifier
    let name: String
    let size: CGFloat
    let frameSpace: AnyHashable
    let focused: Bool
    let selected: Bool
    let hidden: Bool
    let dropTarget: Bool
    let hideNames: Bool
    let uninstall: Bool
    let motionVisible: Bool
    let renamingApp: Bool
    let renamingFolder: Bool
    let showingInformation: Bool
    let hasAlias: Bool
    let folders: FolderMenuState
    let runningApplication: NSRunningApplication?
    let reduceMotion: Bool
}
