// 应用核心生命周期代理，负责初始化无边框启动台窗口、全局快捷键、触发角与文件来源监听。
// 协调 Store 状态、AppKit 窗口/菜单系统与底层事件处理器之间的回调绑定。
import AppKit
import SwiftUI
import Carbon
import Combine

/// 允许无边框（.borderless）窗口成为 key/main 窗口，以正常接收键盘与输入法事件。
final class LauncherWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // 无边框窗口内多数视图不可成为 first responder，点击这类区域时 AppKit 不会结束文本编辑，
    // 导致重命名输入框"失焦不保存"；在派发按下事件前主动让出 first responder 以触发失焦提交。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .otherMouseDown {
            if let editor = firstResponder as? NSTextView, editor.isFieldEditor,
            !editor.convert(editor.bounds, to: nil).contains(event.locationInWindow) {
                makeFirstResponder(nil)
            }
        }
        super.sendEvent(event)
    }
}

/// 管理启动台应用生命周期、系统级事件桥接与窗口代理回调。
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = Store()
    var window: NSWindow!
    var status: NSStatusItem!
    let hotkeys = HotKeyController()
    let systemLaunchKey = SystemLaunchKeyController()
    let pinch = PinchGestureController()
    var handler: EventHandlerRef?
    var monitor: Any?
    var cornerObservation: AnyCancellable?
    var sourceObservation: AnyCancellable?
    var appliedIconStyle: IconStyle?
    var appliedIconAppearance: IconAppearance?
    var appearanceObservation: NSKeyValueObservation?
    lazy var corner = HotCorner { [weak self] in self?.toggle() }
    lazy var sourceMonitor = ApplicationSourceMonitor(
        changed: { [weak self] in self?.store.scan(changes: $0) },
        failure: { [weak self] in self?.store.reportSourceMonitorFailure($0) })
    var pageWheel = PageWheelInput()
    var visibilityRevision = 0
    let menuBar = LauncherMenuBar()
    let dock = LauncherDock()
    lazy var focus = LauncherFocus(state: { [unowned self] in
                                           LauncherFocus.State(visible: self.window.isVisible, hidden: NSApp.isHidden,
                            active: NSApp.isActive, launcherIsKey: self.window.isKeyWindow,
                            otherWindowIsKey: NSApp.keyWindow != nil && NSApp.keyWindow !== self.window,
                            hasDialog: self.window.attachedSheet != nil || NSApp.modalWindow != nil)
                                          }, activate: { NSApp.activate(ignoringOtherApps: true) },
                                   makeKey: { [unowned self] in self.window.makeKeyAndOrderFront(nil) },
                                   dismiss: { [unowned self] in self.hide() })

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 登录项自动启动时仅常驻菜单栏与热键，不主动弹出全屏启动台抢占焦点。
        let launchedAsLoginItem = LoginLaunch.isBackgroundStartup
        // 启动初期按已保存配置设置 ActivationPolicy，避免 Dock 图标出现短暂闪烁。
        let initialPolicy: NSApplication.ActivationPolicy = store.layout.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != initialPolicy {
            NSApp.setActivationPolicy(initialPolicy)
        }
        window = LauncherWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760), styleMask: [.borderless], backing: .buffered, defer: false)
        window.title = "LaunchHub"; window.isReleasedWhenClosed = false; window.delegate = self
        window.backgroundColor = .clear; window.isOpaque = false; window.hasShadow = false
        store.dialogWindow = window

        wireStoreCallbacks()
        // 在加载图标与构建 SwiftUI 视图树前先注册呼出入口，确保启动初期即可响应热键。
        installHotKeyHandler()
        configureSystemLaunchKey()
        configurePinchGesture()
        installObservers()

        do { try store.initializeFirstLaunch(registerLoginItem: LoginStartup.enable) }
        catch { store.error = "初始化默认设置失败：\(error.localizedDescription)" }

        // 先安装目录监听再触发后台扫描，使枚举与 UI 构建并行且不漏掉期间的文件变更。
        store.scan()
        installStatusAndMenus()
        configureIcon(); configurePresence()
        installLocalEventMonitor()
        window.contentView = NSHostingView(rootView: LauncherView(store: store))
        if !launchedAsLoginItem { show() }
    }

    /// 将 Store 的 UI 与业务回调绑定到 AppKit 窗口、快捷键及目录监听服务。
    private func wireStoreCallbacks() {
        store.dismiss = { [weak self] in self?.hide() }
        store.restoreAfterFailedLaunch = { [weak self] in self?.show() }
        store.onIconStyleChange = { [weak self] style in
                                   guard let self else { throw LayoutError.invalid("应用图标服务已停止") }
                                   let appearance = IconAppearance(resolving: NSApp.effectiveAppearance)
                                   NSApp.applicationIconImage = try self.store.iconPreview(style, appearance: appearance)
                                   self.appliedIconStyle = style
                                   self.appliedIconAppearance = appearance
                                  }
        store.onIconStyleSaved = { DistributedNotificationCenter.default().post(name: IconStyle.changed, object: nil) }
        store.onAppearanceChanged = { [weak self] in
                                     self?.configureWindow(); self?.configureIcon(); self?.configurePresence(); self?.registerHotkey()
                                    }
        store.onShortcutChange = { [weak self] shortcut in
                                  guard let self else { throw LayoutError.invalid("快捷键服务已停止") }
                                  try self.hotkeys.replace(with: shortcut)
                                 }
        store.prepareApplicationScan = { [weak self] in
                                        guard let self else { throw LayoutError.invalid("应用来源监听已停止") }
                                        return try self.sourceMonitor.configure(ApplicationSourceConfiguration(layout: self.store.layout),
                                                    knownApplications: Set(self.store.apps.keys)).scan
                                       }
        store.onSourceReconnect = { [weak self] in
            guard let self else { return }
            self.sourceMonitor.invalidateRoots()
            self.store.scan()
        }
    }

    /// 配置 F4（启动台键）系统按键监听；在录制快捷键、设置、整理或重命名等模态场景下忽略触发。
    private func configureSystemLaunchKey() {
        systemLaunchKey.onActivate = { [weak self] in
                                      guard let self, !self.store.recordingShortcut, !self.store.settings,
                                      !self.store.reorganizing, self.store.uninstallRequest == nil, !self.store.isRenaming else { return }
                                      self.toggle()
                                     }
        systemLaunchKey.onFailure = { [weak self] message in
                                     self?.store.systemLaunchKeyRunning = false
                                     self?.store.systemLaunchKeyIssue = message
                                    }
        store.onSystemLaunchKeyChange = { [weak self] enabled in
                                         guard let self else { throw LayoutError.invalid("F4 启动台键服务已停止") }
                                         defer { self.store.systemLaunchKeyRunning = self.systemLaunchKey.isRunning }
                                         try self.systemLaunchKey.setEnabled(enabled)
                                        }
        store.reconnectSystemLaunchKey()
    }

    /// 配置触控板捏合手势监听，并在设置或模态场景中忽略手势触发。
    private func configurePinchGesture() {
        pinch.onGesture = { [weak self] direction in self?.handlePinch(direction) }
        pinch.onFailure = { [weak self] message in
            self?.store.pinchRunning = false
            self?.store.pinchIssue = message
        }
        store.onPinchModeChange = { [weak self] mode in
            guard let self else { throw LayoutError.invalid("触控板手势服务已停止") }
            defer { self.store.pinchRunning = self.pinch.isRunning }
            try self.pinch.setMode(mode)
        }
        store.reconnectPinchGesture()
    }

    /// 内捏打开启动台，外张收起启动台。
    private func handlePinch(_ direction: PinchRecognizer.Direction) {
        guard !store.recordingShortcut, !store.settings, !store.reorganizing,
              store.uninstallRequest == nil, !store.isRenaming else { return }
        switch direction {
        case .inward: show()
        case .outward:
            guard window.isVisible, store.presented else { return }
            hide()
        }
    }

    private func installObservers() {
        cornerObservation = store.$layout.map(\.hotCorner).removeDuplicates().sink { [weak self] corner in
                                                                                    self?.corner.configure(corner)
                                                                                   }
        sourceObservation = store.$layout.map(ApplicationSourceConfiguration.init).removeDuplicates().sink { [weak self] _ in
                                                                                                            // @Published 会在属性赋值前触发，延后到下一轮主队列再读取已提交的 layout；直接扫描则同步配置监听器。
                                                                                                            DispatchQueue.main.async { self?.sourcesChanged() }
                                                                                                           }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(volumesChanged), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceOrScreenChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(spaceOrScreenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.configureIcon() }
        }
    }

    func sourcesChanged() {
        do {
            let update = try sourceMonitor.configure(ApplicationSourceConfiguration(layout: store.layout), knownApplications: Set(store.apps.keys))
            if let changes = update.scan { store.scan(changes: changes) }
        } catch { store.reportSourceMonitorFailure("应用来源监听失败：\(error.localizedDescription)") }
    }

    /// 卷挂载/卸载/重命名后使监听根路径失效并触发重新扫描。
    @objc func volumesChanged() { sourceMonitor.invalidateRoots(); store.scan() }
    @objc func spaceOrScreenChanged() { updateSystemPresentation(force: true) }

    func applicationWillTerminate(_ notification: Notification) {
        // 退出前恢复系统菜单栏与程序坞显示，并依次停止监听流与全局事件处理器。
        do { try menuBar.setHidden(false) }
        catch { NSLog("Menu bar restoration failed: %@", error.localizedDescription) }
        dock.setHidden(false)
        sourceObservation = nil; cornerObservation = nil; appearanceObservation = nil
        sourceMonitor.stop(); corner.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        systemLaunchKey.stop()
        pinch.stop()
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let handler { RemoveEventHandler(handler) }
    }
}
