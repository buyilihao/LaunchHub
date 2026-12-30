// AppDelegate 窗口呈现扩展：管理全屏/窗口模式切换、显隐淡入淡出动画、焦点恢复与系统菜单栏隐藏。
// 与 LauncherFocus、LauncherMenuBar 协作，保证多桌面、弹窗及 ActivationPolicy 切换时的状态一致。
import AppKit
import QuartzCore

extension AppDelegate {
    /// 按布局设置更新目标屏幕、全屏/窗口样式以及系统菜单栏可见性。
    func configureWindow() {
        let screen: NSScreen
        do { screen = try ScreenPlacement.resolve(store.layout.screen) }
        catch { store.error = error.localizedDescription; return }
        if store.presentationScreen != screen { store.presentationScreen = screen }
        if store.layout.fullscreen {
            let targetMask: NSWindow.StyleMask = [.borderless]
            // 置于 Dock 窗口层级之下（dockWindow - 1），覆盖桌面且不遮挡 Dock 与系统浮层。
            let targetLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
            let targetBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            if window.styleMask != targetMask { window.styleMask = targetMask }
            if window.level != targetLevel { window.level = targetLevel }
            if window.collectionBehavior != targetBehavior { window.collectionBehavior = targetBehavior }
            if window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
        } else {
            let targetMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            if window.styleMask != targetMask {
                window.styleMask = targetMask
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
            }
            if window.level != .normal { window.level = .normal }
            let minSize = NSSize(width: 800, height: 580)
            if window.minSize != minSize { window.minSize = minSize }
            let frame = screen.visibleFrame
            let targetFrame = NSRect(x: frame.midX - min(1100, frame.width) / 2,
                                     y: frame.midY - min(760, frame.height) / 2,
                                     width: min(1100, frame.width),
                                     height: min(760, frame.height))
            if window.frame != targetFrame { window.setFrame(targetFrame, display: true) }
        }
        updateSystemPresentation()
    }

    /// 仅在全屏模式且启动台实际处于前台激活状态时隐藏系统菜单栏，并按设置隐藏程序坞。
    func updateSystemPresentation(force: Bool = false) {
        let hideChrome = store.layout.fullscreen && focus.requested && window.isVisible && NSApp.isActive && !NSApp.isHidden
        do { try menuBar.setHidden(hideChrome, force: force && hideChrome) }
        catch { store.error = error.localizedDescription }
        let hideDock = hideChrome && store.layout.hideDock
        dock.setHidden(hideDock, force: force && hideDock)
    }

    func configureIcon() {
        guard appliedIconStyle != store.layout.iconStyle else { return }
        do { try store.onIconStyleChange?(store.layout.iconStyle); store.onIconStyleSaved?() }
        catch { store.error = error.localizedDescription }
    }

    /// 同步状态栏与 Dock 图标可见性；切换 ActivationPolicy 后若窗口可见则重新激活前置。
    func configurePresence() {
        status?.isVisible = store.layout.showMenuBarIcon
        let policy: NSApplication.ActivationPolicy = store.layout.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            guard NSApp.setActivationPolicy(policy) else { store.error = "无法修改程序坞图标显示状态"; return }
            if window.isVisible { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
        }
    }

    /// 显示启动台并执行淡入动画；借助 visibilityRevision 防止并发显隐回调互相覆盖。
    @objc func show() {
        if window.isVisible && store.presented {
            NSApp.unhide(nil)
            NSApp.activate(ignoringOtherApps: true)
            focus.begin()
            updateSystemPresentation(force: true)
            return
        }
        visibilityRevision += 1
        let revision = visibilityRevision
        pageWheel = PageWheelInput()
        store.prepareForPresentation()
        configureWindow()
        if !window.isVisible { window.alphaValue = 0 }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        focus.begin()
        updateSystemPresentation(force: true)
        DispatchQueue.main.async { [weak self] in
                                  guard let self, self.visibilityRevision == revision else { return }
                                  if self.focus.requested, self.window.isVisible, !NSApp.isHidden {
                                      if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
                                      if !self.window.isKeyWindow, self.window.attachedSheet == nil, NSApp.modalWindow == nil {
                                          self.window.makeKeyAndOrderFront(nil)
                                      }
                                      self.updateSystemPresentation(force: true)
                                  }
                                  if !self.store.presented { self.store.presented = true }
                                  NSAnimationContext.runAnimationGroup { context in
                                                  context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.24
                                                  context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                                                  self.window.animator().alphaValue = 1
                                                 }
                                 }
        // 安装包 postinstall 拉起应用时，Installer 可能尚未完全退场导致激活滞后。
        // 仅在仍处于请求显示且未被隐藏时补发激活与菜单栏同步，不抢夺其他应用或弹窗焦点。
        for delay in [0.15, 0.45] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                                                                     guard let self, self.visibilityRevision == revision, self.focus.requested,
                                                                     self.window.isVisible, !NSApp.isHidden else { return }
                                                                     let hadDialog = self.window.attachedSheet != nil || NSApp.modalWindow != nil
                                                                     if !NSApp.isActive {
                                                                         NSApp.activate(ignoringOtherApps: true)
                                                                         if !hadDialog { self.window.makeKeyAndOrderFront(nil) }
                                                                     }
                                                                     if !self.menuBar.hidden || delay == 0.15 {
                                                                         self.updateSystemPresentation(force: true)
                                                                     }
                                                                    }
        }
        NotificationCenter.default.post(name: .launcherShown, object: nil)
    }

    /// 淡出隐藏启动台，动画完成后校验 visibilityRevision 再 orderOut，避免误隐藏已重新呼出的窗口。
    func hide() {
        focus.end()
        updateSystemPresentation()
        guard window.isVisible else { return }
        visibilityRevision += 1
        let revision = visibilityRevision
        if store.presented { store.presented = false }
        store.updateModifiers([]); store.cancelDrag(); store.recordHidden()
        NSAnimationContext.runAnimationGroup { context in
                                              context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16
                                              context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                                              window.animator().alphaValue = 0
                                             } completionHandler: { [weak self] in
                              MainActor.assumeIsolated {
                                  guard let self, self.visibilityRevision == revision else { return }
                                  self.window.orderOut(nil)
                              }
                             }
    }

    func toggle() { window.isVisible && store.presented && NSApp.isActive ? hide() : show() }

    // 关闭窗口仅隐藏启动台，不退出常驻进程。
    func windowShouldClose(_ sender: NSWindow) -> Bool { hide(); return false }

    func windowDidResignKey(_ notification: Notification) {
        store.updateModifiers([])
        pageWheel = PageWheelInput()
        focus.scheduleRecovery()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        store.updateModifiers(NSEvent.modifierFlags)
        updateSystemPresentation(force: true)
    }

    func windowDidEndSheet(_ notification: Notification) { focus.scheduleRecovery() }

    func applicationDidResignActive(_ notification: Notification) {
        // 切换 ActivationPolicy（.regular <-> .accessory）时会发出短暂的 resign 通知，
        // 此时本应用仍是前台应用，需立即恢复激活与焦点状态。
        if NSWorkspace.shared.frontmostApplication == NSRunningApplication.current,
           focus.requested, window.isVisible, !NSApp.isHidden {
            NSApp.activate(ignoringOtherApps: true)
            if window.attachedSheet == nil, NSApp.modalWindow == nil {
                window.makeKeyAndOrderFront(nil)
            }
            updateSystemPresentation(force: true)
            return
        }
        focus.resignActive(); updateSystemPresentation()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        focus.scheduleRecovery()
        updateSystemPresentation(force: true)
    }

    func applicationDidHide(_ notification: Notification) { updateSystemPresentation() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 模态场景（设置、录制快捷键、整理、重命名、弹窗等）下保持原有唤起语义，不做显隐切换。
        let hasModalTask = store.recordingShortcut || store.settings || store.reorganizing
        || store.uninstallRequest != nil || store.isRenaming
        || window.attachedSheet != nil || NSApp.modalWindow != nil
        if hasModalTask { show(); return true }
        // Dock 图标二次点击切换：启动台已呈现且应用处于前台时收起窗口回到桌面，否则唤起。
        toggle()
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
