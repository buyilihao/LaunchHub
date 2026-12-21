// 启动台命中几何仓库：跨 NSHostingView 边界保存已落定坐标，避免坐标刷新引起 SwiftUI 视图重建。

import Foundation
import CoreGraphics

/// 跨原生宿主边界采集的几何快照，仅用于输入与命中测试；更新坐标不会使 SwiftUI 视图体失效。
struct LayerMotionGeometry: Equatable {
    var tiles: [String: TileHitArea] = [:]
    var cells: [String: CGRect] = [:]
    var pages: [Int: CGRect] = [:]
    var uninstall: [String: CGRect] = [:]
    var grid: CGRect?
    var folder: CGRect?
    var controls: [CGRect] = []
}

/// 非发布（non-publishing）引用容器，保存启动台已落定几何，服务于指针命中、文件夹缩放起点查找与重排投影。
@MainActor final class LauncherHitGeometry {
    /// 单个上下文（根网格或文件夹）的几何槽位；记录 owner 以防旧宿主卸载时误清当前活跃宿主的数据。
    private struct Slot {
        var container = LayerMotionGeometry()
        var containerOwner: ObjectIdentifier?
        var page = LayerMotionGeometry()
        var pageOwner: ObjectIdentifier?
        var computedCells: [String: CGRect] = [:]
        var computedCellsOwner: ObjectIdentifier?
    }

    private var root = Slot()
    private var folder = Slot()
    private var activeIsFolder = false
    private var scrolling = false
    private var recordRootTiles = true
    private var directOverride = false
    private var overrideTiles: [String: TileHitArea] = [:]
    private var overrideCells: [String: CGRect] = [:]
    private var overridePages: [Int: CGRect] = [:]
    private var overrideUninstall: [String: CGRect] = [:]
    private var overrideGrid: CGRect?
    private var overrideFolder: CGRect?
    private var overrideControls: [CGRect] = []

    /// 缓存最近一次根网格图标位置，供文件夹展开/收起转场查询源图标矩形。
    private(set) var rootTiles: [String: TileHitArea] = [:]

    init() {}

    /// 直接注入静态几何的初始化器，供独立 InteractionSurface 测试夹具使用。
    init(tiles: [String: TileHitArea], cells: [String: CGRect], pageFrames: [Int: CGRect],
         uninstallFrames: [String: CGRect], gridBounds: CGRect?, folderBounds: CGRect?,
         controlFrames: [CGRect]) {
        directOverride = true
        overrideTiles = tiles
        overrideCells = cells
        overridePages = pageFrames
        overrideUninstall = uninstallFrames
        overrideGrid = gridBounds
        overrideFolder = folderBounds
        overrideControls = controlFrames
    }

    func setActive(folder isFolder: Bool, scrolling: Bool, recordRootTiles: Bool) {
        activeIsFolder = isFolder
        self.scrolling = scrolling
        self.recordRootTiles = recordRootTiles
        refreshRootTilesIfNeeded()
    }

    func updateContainer(isFolder: Bool, owner: ObjectIdentifier, geometry: LayerMotionGeometry) {
        if isFolder {
            folder.containerOwner = owner
            folder.container = geometry
        } else {
            root.containerOwner = owner
            root.container = geometry
            refreshRootTilesIfNeeded()
        }
    }

    func clearContainer(isFolder: Bool, owner: ObjectIdentifier) {
        if isFolder {
            guard folder.containerOwner == owner else { return }
            folder.container = LayerMotionGeometry()
            folder.containerOwner = nil
        } else {
            guard root.containerOwner == owner else { return }
            root.container = LayerMotionGeometry()
            root.containerOwner = nil
        }
    }

    func updatePage(isFolder: Bool, owner: ObjectIdentifier, geometry: LayerMotionGeometry) {
        if isFolder {
            folder.pageOwner = owner
            folder.page = geometry
        } else {
            root.pageOwner = owner
            root.page = geometry
            refreshRootTilesIfNeeded()
        }
    }

    func clearPage(isFolder: Bool, owner: ObjectIdentifier) {
        if isFolder {
            guard folder.pageOwner == owner else { return }
            folder.page = LayerMotionGeometry()
            folder.pageOwner = nil
        } else {
            guard root.pageOwner == owner else { return }
            root.page = LayerMotionGeometry()
            root.pageOwner = nil
        }
    }

    func updateComputedCells(isFolder: Bool, owner: ObjectIdentifier, cells: [String: CGRect]) {
        if isFolder {
            folder.computedCellsOwner = owner
            folder.computedCells = cells
        } else {
            root.computedCellsOwner = owner
            root.computedCells = cells
        }
    }

    func clearComputedCells(isFolder: Bool, owner: ObjectIdentifier) {
        if isFolder {
            guard folder.computedCellsOwner == owner else { return }
            folder.computedCells = [:]
            folder.computedCellsOwner = nil
        } else {
            guard root.computedCellsOwner == owner else { return }
            root.computedCells = [:]
            root.computedCellsOwner = nil
        }
    }

    private func refreshRootTilesIfNeeded() {
        guard !activeIsFolder, recordRootTiles else { return }
        let current = scrolling ? root.container.tiles : root.page.tiles
        if !current.isEmpty { rootTiles = current }
    }

    private var activeSlot: Slot { activeIsFolder ? folder : root }

    var tiles: [String: TileHitArea] {
        get {
            if directOverride { return overrideTiles }
            return scrolling ? activeSlot.container.tiles : activeSlot.page.tiles
        }
        set {
            if directOverride { overrideTiles = newValue; return }
            if activeIsFolder {
                if scrolling { folder.container.tiles = newValue } else { folder.page.tiles = newValue }
            } else {
                if scrolling { root.container.tiles = newValue } else { root.page.tiles = newValue }
                refreshRootTilesIfNeeded()
            }
        }
    }

    var cells: [String: CGRect] {
        get {
            if directOverride { return overrideCells }
            if scrolling { return activeSlot.container.cells }
            // 分页模式下优先使用确定性布局算出的 computedCells，避免依赖 PreferenceKey 上报时序。
            return activeSlot.computedCells.isEmpty ? activeSlot.page.cells : activeSlot.computedCells
        }
        set {
            if directOverride { overrideCells = newValue; return }
            if activeIsFolder {
                if scrolling { folder.container.cells = newValue } else { folder.computedCells = newValue }
            } else {
                if scrolling { root.container.cells = newValue } else { root.computedCells = newValue }
            }
        }
    }

    var pageFrames: [Int: CGRect] {
        get { directOverride ? overridePages : activeSlot.container.pages }
        set {
            if directOverride { overridePages = newValue; return }
            if activeIsFolder { folder.container.pages = newValue } else { root.container.pages = newValue }
        }
    }

    var uninstallFrames: [String: CGRect] {
        get {
            if directOverride { return overrideUninstall }
            return scrolling ? activeSlot.container.uninstall : activeSlot.page.uninstall
        }
        set {
            if directOverride { overrideUninstall = newValue; return }
            if activeIsFolder {
                if scrolling { folder.container.uninstall = newValue } else { folder.page.uninstall = newValue }
            } else {
                if scrolling { root.container.uninstall = newValue } else { root.page.uninstall = newValue }
            }
        }
    }

    var gridBounds: CGRect? {
        get { directOverride ? overrideGrid : activeSlot.container.grid }
        set {
            if directOverride { overrideGrid = newValue; return }
            if activeIsFolder { folder.container.grid = newValue } else { root.container.grid = newValue }
        }
    }

    var folderBounds: CGRect? {
        get { directOverride ? overrideFolder : (activeIsFolder ? folder.container.folder : nil) }
        set {
            if directOverride { overrideFolder = newValue; return }
            if activeIsFolder { folder.container.folder = newValue }
        }
    }

    var controlFrames: [CGRect] {
        get { directOverride ? overrideControls : activeSlot.container.controls }
        set {
            if directOverride { overrideControls = newValue; return }
            if activeIsFolder { folder.container.controls = newValue } else { root.container.controls = newValue }
        }
    }
}
