// Store 导航与呈现生命周期扩展：负责窗口显隐复位、分页边界裁剪、键盘网格导航与应用启动。

import AppKit

extension Store {
    /// 窗口即将展示时清理搜索/选区/重命名等瞬态状态，并按返回策略决定是否回到首页。
    func prepareForPresentation(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        presentationRevision += 1
        guard !hasPresented || hiddenSince != nil else { return }
        let returnHome = !hasPresented || hiddenSince.map { layout.pageReturnPolicy.shouldReturn(after: now - $0) } == true
        if !query.isEmpty { query = "" }
        selection = []
        if keyboardFocus != nil { keyboardFocus = nil }
        if renamingApp != nil { renamingApp = nil }
        if renamingFolder != nil { renamingFolder = nil }
        if returnHome { returnToHome() }
        clampPage()
        hasPresented = true; hiddenSince = nil
    }

    /// 记录窗口隐藏时刻并关闭卸载模式，供下次展示判断是否超过自动回首页时长。
    func recordHidden(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        endUninstallMode()
        if hasPresented, hiddenSince == nil { hiddenSince = now }
    }

    /// 校验已打开文件夹及页码有效性，避免内容缩减后页码越界。
    func clampPage() {
        if let openFolder, !layout.folders.contains(where: { $0.id == openFolder }) {
            self.openFolder = nil
            if page != rootPage { page = rootPage }
        }
        let clamped = max(0, min(page, displayedPages.count - 1))
        if page != clamped { page = clamped }
    }

    /// 滚轮触达首末页边缘时不修改页码，也不触发整个网格无效化重绘。
    @discardableResult func turnPage(_ direction: Int) -> Bool {
        guard direction != 0, !layout.scrolling else { return false }
        if direction < 0, page == 0 { return false }
        let destination = max(0, min(displayedPages.count - 1, page + (direction > 0 ? 1 : -1)))
        guard destination != page else { return false }
        page = destination
        return true
    }

    func closeFolder() {
        if openFolder != nil { openFolder = nil }
        if page != rootPage { page = rootPage }
        clampPage()
    }

    /// 按层级消费 Esc：卸载模式 -> 清空搜索 -> 关闭文件夹 -> 隐藏启动台。
    @discardableResult func handleEscape() -> Bool {
        // 编辑器、弹窗表单与进行中的拖拽各自接管 Esc 处理。
        guard !settings, !reorganizing, !isRenaming, !recordingShortcut,
              !showingInformation, uninstallRequest == nil, error == nil, dragging.isEmpty else { return false }
        if uninstallMode { endUninstallMode() }
        else if !query.isEmpty { query = "" }
        else if openFolder != nil { closeFolder() }
        else { dismiss?() }
        return true
    }

    func returnToHome() {
        if !query.isEmpty { query = "" }
        beforeSearch = nil
        if openFolder != nil { openFolder = nil }
        rootPage = 0
        if page != 0 { page = 0 }
        selection = []
        if keyboardFocus != nil { keyboardFocus = nil }
    }

    var currentItems: [String] {
        if layout.scrolling { return visible }
        let pages = displayedPages
        return pages.isEmpty ? [] : pages[max(0, min(page, pages.count - 1))]
    }

    /// 当前键盘高亮项：多选非空时不显示焦点；搜索态下未显式移动焦点时默认命中首项。
    var focusedItem: String? {
        guard selection.isEmpty, !query.isEmpty || keyboardFocus != nil else { return nil }
        let items = currentItems
        if let keyboardFocus, items.contains(keyboardFocus) { return keyboardFocus }
        return query.isEmpty ? nil : items.first
    }

    var keyboardTarget: String? {
        currentItems.first(where: { selection.contains($0) }) ?? focusedItem ?? currentItems.first
    }

    /// 处理方向键网格导航（123/124/125/126 分别对应左/右/下/上），分页模式下可随焦点自动翻页。
    func navigateGrid(keyCode: UInt16) {
        let step: Int
        switch keyCode {
        case 123 where query.isEmpty: step = -1
        case 124 where query.isEmpty: step = 1
        case 125: step = query.isEmpty ? layout.columns : 1
        case 126: step = query.isEmpty ? -layout.columns : -1
        default: return
        }
        let pages = layout.scrolling ? [visible] : displayedPages
        let all = pages.flatMap { $0 }
        guard !all.isEmpty else { keyboardFocus = nil; return }
        let current = focusedItem ?? currentItems.first(where: { selection.contains($0) })
        let destination: String
        if let current, let index = all.firstIndex(of: current) {
            destination = all[max(0, min(all.count - 1, index + step))]
        } else {
            guard let first = currentItems.first else { return }
            destination = first
        }
        selection = []
        if !layout.scrolling, let targetPage = pages.firstIndex(where: { $0.contains(destination) }) { page = targetPage }
        keyboardFocus = destination
    }

    func activateKeyboardTarget() { if let id = keyboardTarget { activate(id) } }

    /// 激活指定项目：文件夹则展开并聚焦首项；应用则立即隐退窗口并异步启动，失败时按修订号安全恢复。
    func activate(_ id: String) {
        if layout.folders.contains(where: { $0.id == id }) {
            rootPage = page; openFolder = id; if page != 0 { page = 0 }; selection = []
            let first = currentItems.first
            if keyboardFocus != first { keyboardFocus = first }
            return
        }
        guard apps[id] != nil else { error = "应用不存在：\(id)"; return }
        launchRevision += 1
        let request = launchRevision
        let presentation = presentationRevision
        // 立即让出屏幕：Launch Services 可能在进程出现很久后才回调，延迟成功不得隐藏已重新打开的启动台。
        dismiss?()
        openApplication(URL(fileURLWithPath: id)) { [weak self] error in
            guard let self else { return }
            if let error {
                self.error = "无法启动“\(self.name(id))”：\(error.localizedDescription)"
                if self.launchRevision == request, self.presentationRevision == presentation, !self.presented {
                    self.restoreAfterFailedLaunch?()
                }
            } else {
                self.layout.lastOpened[id] = Date()
                self.save()
            }
        }
    }
}
