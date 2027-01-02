// 启动台核心状态存储（@MainActor），集中管理布局、应用清单、交互状态、持久化与扫描协调。
// 与 LayoutRepository、LauncherProjection、FolderArtworkCache 及各类 Store 扩展协作。

import AppKit
import SwiftUI

/// 启动台单一数据源：持有已发布视图状态并协调磁盘持久化与后台应用扫描。
@MainActor final class Store: ObservableObject {
    weak var dialogWindow: NSWindow?
    @Published var presented = false
    @Published var layout = Layout() {
        didSet {
            projection.layoutChanged(from: oldValue, to: layout)
            if layout.folders != oldValue.folders { folderArtwork.retain(layout.folders) }
        }
    }
    @Published var apps: [String: Application] = [:] { didSet { appsRevision &+= 1; projection.applicationsChanged() } }
    private(set) var appsRevision: UInt64 = 0
    let projection = LauncherProjection()
    let folderArtwork = FolderArtworkCache()
    /// 搜索关键词：进入搜索时快照当前文件夹与页码，清空后自动还原。
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            projection.invalidateProjection()
            selection = []; keyboardFocus = nil
            if query.isEmpty {
                if let beforeSearch {
                    openFolder = beforeSearch.folder
                    page = beforeSearch.page
                    self.beforeSearch = nil
                    clampPage()
                }
            } else {
                if oldValue.isEmpty { beforeSearch = (openFolder, page) }
                page = 0
            }
        }
    }
    @Published var page = 0 { didSet { if page != oldValue, keyboardFocus != nil { keyboardFocus = nil } } }
    @Published private var selectedItems: Set<String> = []
    /// 当前多选集合：存在选中项时清除键盘焦点，保证二者视觉与操作互斥。
    var selection: Set<String> {
        get { selectedItems }
        set {
            if selectedItems != newValue { selectedItems = newValue }
            if !newValue.isEmpty, keyboardFocus != nil { keyboardFocus = nil }
        }
    }
    @Published var keyboardFocus: String?
    @Published var openFolder: String? { didSet { if openFolder != oldValue { projection.invalidateProjection(); keyboardFocus = nil } } }
    var rootPage = 0
    var beforeSearch: (folder: String?, page: Int)?
    var hiddenSince: TimeInterval?
    var hasPresented = false
    @Published var error: String?
    @Published var scanning = false
    @Published var settings = false
    @Published var reorganizing = false
    @Published var uninstallRequest: UninstallRequest?
    @Published var renamingApp: String?
    @Published var renamingFolder: String?
    var isRenaming: Bool { renamingApp != nil || renamingFolder != nil }
    @Published var systemLaunchKeyRunning = false
    @Published var systemLaunchKeyIssue: String?
    var onSystemLaunchKeyChange: ((Bool) throws -> Void)?
    @Published var pinchRunning = false
    @Published var pinchIssue: String?
    var onPinchModeChange: ((PinchMode) throws -> Void)?
    @Published var iconPreviews: [String: NSImage] = [:]
    var onIconStyleChange: ((IconStyle) throws -> Void)?
    var onIconStyleSaved: (() -> Void)?
    @Published var showingInformation = false
    @Published var optionHeld = false
    @Published var longPressUninstall = false
    @Published var appearancePreviews: [AppearanceField: Double] = [:]
    @Published var presentationScreen: NSScreen?
    var arrangementDisplayed: [String] = []
    var arrangementPage = 0
    @Published var arrangementUndoAvailable = false
    var arrangementUndo: Layout?
    var arrangementAfter: Layout?
    var arrangementColors = ArtworkColorCache()
    @Published var dragging: [String] = []
    @Published var dropIntent: DropIntent?
    let dragVisual = DragVisualState()
    var dragPoint: CGPoint? {
        get { dragVisual.point }
        set { if newValue != dragVisual.point { dragVisual.point = newValue } }
    }
    var dragIconSize: CGFloat = 0
    var pageTurnTask: Task<Void, Never>?
    var pendingPage: Int?
    @Published var recordingShortcut = false
    var onShortcutChange: ((KeyShortcut?) throws -> Void)?
    var onAppearanceChanged: (() -> Void)?
    var onSourceReconnect: (() -> Void)?
    @Published var sourceIssues: [String] = []
    var dismiss: (() -> Void)?
    var restoreAfterFailedLaunch: (() -> Void)?
    let openApplication: ApplicationLaunching.Open
    // 修订号用于区分异步启动回调与后续重开/新启动，避免过期回调误恢复窗口。
    var presentationRevision = 0
    var launchRevision = 0
    private var needsFirstLaunchSetup = false
    let repository: LayoutRepository
    var stateURL: URL { repository.url }
    var prepareApplicationScan: (() throws -> ApplicationSourceChanges?)?

    // 该私有协调器生命周期不超过 Store：异步扫描任务仅弱持有自身。
    private lazy var applicationScan = ApplicationScanCoordinator(
        configuration: { [unowned self] in ApplicationSourceConfiguration(layout: layout) },
        applications: { [unowned self] in apps },
        prepare: { [unowned self] in try prepareApplicationScan?() },
        publish: { [unowned self] applications, result in applyScan(applications, result: result) },
        scanningChanged: { [unowned self] in scanning = $0 },
        issues: { [unowned self] in reportSourceIssues($0) })

    init(stateURL: URL? = nil, openApplication: @escaping ApplicationLaunching.Open = ApplicationLaunching.open) {
        self.openApplication = openApplication
        repository = LayoutRepository(url: stateURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LaunchHub/layout.json"))
        do {
            if let saved = try repository.load() { layout = saved }
            else {
                needsFirstLaunchSetup = true
                // macOS 自带的 Apps 与启动台用途重复，全新安装默认隐藏；之后仍可在设置中取消隐藏。
                layout.hidden = ["/System/Applications/Apps.app"]
            }
        } catch { self.error = "读取布局失败：\(error.localizedDescription)" }
    }

    /// 首次启动初始化：仅在本地尚无布局文件时持久化默认配置并注册登录项。
    func initializeFirstLaunch(registerLoginItem: () throws -> Void) throws {
        guard needsFirstLaunchSetup else { return }
        // 先保存再注册，确保后续启动尊重用户关闭登录项（即使系统授权失败），且注册错误仍会上报至 UI。
        try persist(layout)
        needsFirstLaunchSetup = false
        try registerLoginItem()
    }

    func save() {
        do { try persist(layout) } catch { self.error = "保存布局失败：\(error.localizedDescription)" }
    }

    func persist(_ candidate: Layout, recovering: Bool = false) throws {
        try repository.save(candidate, recovering: recovering)
    }

    /// 以“拷贝修改 -> 持久化校验 -> 发布状态”的事务方式变更布局，失败时保持原状态不变。
    @discardableResult func change(preservingPage: Bool = false, _ body: (inout Layout) -> Void) -> Bool {
        var candidate = layout; body(&candidate)
        do {
            try persist(candidate); layout = candidate
            if !preservingPage, page != 0 { page = 0 }
            clampPage(); selection = []; if keyboardFocus != nil { keyboardFocus = nil }
            return true
        } catch { self.error = "保存布局失败：\(error.localizedDescription)"; return false }
    }

    func scan() { scan(changes: .complete) }
    func scan(changes: ApplicationSourceChanges) { applicationScan.scan(changes: changes) }

    func reportSourceIssues(_ next: [String]) {
        if sourceIssues != next { sourceIssues = next }
    }

    /// 记录来源监听流故障（如 FSEvents 事件缺失），成功后由下一次扫描配置清除。
    func reportSourceMonitorFailure(_ message: String) {
        applicationScan.reportMonitorFailure(message)
    }

    /// 重新连接来源监听并触发全量扫描，供设置页“重新连接”按钮调用。
    func reconnectSources() {
        if let onSourceReconnect { onSourceReconnect() } else { scan() }
    }

    private func issue(_ message: String, references path: String) -> Bool {
        let forms = Set([path, SourceSelection.lexicalPath(path), SourceSelection.canonicalPath(path)])
        return forms.contains { form in
            guard !form.isEmpty, let range = message.range(of: form) else { return false }
            let tail = message[range.upperBound...]
            return tail.isEmpty || tail.hasPrefix("：") || tail.hasPrefix(":") || tail.hasPrefix("\n")
        }
    }

    func sourceIssue(for path: String) -> String? {
        sourceIssues.first { issue($0, references: path) }
    }

    var otherSourceIssues: [String] {
        sourceIssues.filter { message in !layout.sources.contains { issue(message, references: $0) } }
    }

    func sourceAvailable(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// 将扫描结果与现有布局合并：新发现应用按本地化名称排序追加，同时保留离线应用占位。
    private func applyScan(_ applications: [String: Application], result: ApplicationScanResult) {
        if applications != apps { apps = applications }
        var reconciled = layout
        let known = Set(reconciled.order + reconciled.folders.flatMap(\.apps))
        let additions = result.records.values.filter { !known.contains($0.path) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.path)
        reconciled.reconcile(additions)
        if reconciled != layout {
            do { try persist(reconciled); layout = reconciled; clampPage() }
            catch { self.error = "保存布局失败：\(error.localizedDescription)" }
        }
    }

    var displayedPages: [[String]] {
        projection.pages(layout: layout, apps: apps, query: query, openFolder: openFolder)
    }

    /// 拖拽预览直接基于待持久化的候选布局计算分页，不提前发布状态。
    func reorderPages(in candidate: Layout) -> [[String]] {
        let folderIDs = Set(candidate.folders.map(\.id))
        let order = openFolder.flatMap { id in candidate.folders.first { $0.id == id }?.apps } ?? candidate.order
        let members = order.filter { folderIDs.contains($0) || (apps[$0] != nil && !candidate.hidden.contains($0)) }
        return candidate.scrolling ? [members] : candidate.displayPages(members, folder: openFolder)
    }

    var searchOrderBuildCount: Int { projection.searchOrderBuildCount }
    var visible: [String] { projection.visible(layout: layout, apps: apps, query: query, openFolder: openFolder) }
    func name(_ id: String) -> String { LauncherProjection.name(id, layout: layout, apps: apps) }
    func folderIcon(_ id: String) -> NSImage { folderArtwork.image(id, layout: layout, apps: apps) }
}
