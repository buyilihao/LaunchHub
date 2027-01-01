// AppDelegate 输入与菜单扩展：负责 Carbon 全局热键、状态栏图标、主菜单及本地键盘/滚轮监听。
// 过滤输入法组字、模态面板与字段编辑器事件，将纯启动台导航输入转交 Store 处理。
import AppKit
import Carbon

extension AppDelegate {
    /// 安装 Carbon 全局热键事件处理器，收到热键时在非快捷键录制状态下切换启动台显隐。
    func installHotKeyHandler() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, pointer in
            guard let pointer else { return OSStatus(eventNotHandledErr) }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(pointer).takeUnretainedValue()
            DispatchQueue.main.async { if !delegate.store.recordingShortcut { delegate.toggle() } }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if handlerStatus == noErr {
            registerHotkey()
        } else {
            store.error = "无法安装快捷键事件处理器（\(handlerStatus)）"
            store.onShortcutChange = nil
        }
    }

    func registerHotkey() {
        guard !store.recordingShortcut else { return }
        do { try hotkeys.replace(with: store.layout.resolvedShortcut) }
        catch { store.error = error.localizedDescription }
        store.reconnectSystemLaunchKey()
    }

    /// 构建状态栏图标与主菜单（包含标准“编辑”菜单，保证搜索框与重命名框支持 Cmd+C/V/X/A）。
    func installStatusAndMenus() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "LaunchHub")
        status.button?.target = self
        status.button?.action = #selector(statusClick)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let menu = NSMenu()
        menu.addItem(withTitle: "打开启动台", action: #selector(show), keyEquivalent: "")
        menu.addItem(withTitle: "设置…", action: #selector(settings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 LaunchHub", action: #selector(quit), keyEquivalent: "q")
        for item in menu.items { item.target = self }
        NSApp.mainMenu = NSMenu()
        let appMenu = NSMenuItem()
        appMenu.submenu = menu
        NSApp.mainMenu?.addItem(appMenu)

        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        editItem.submenu = editMenu
        NSApp.mainMenu?.addItem(editItem)
    }

    /// 监听窗口本地的修饰键、按键与滚轮事件，驱动网格键盘导航与翻页手势。
    func installLocalEventMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .scrollWheel]) { [weak self] event in
            guard let self, self.window.isKeyWindow else { return event }
            if event.type == .flagsChanged { self.store.updateModifiers(event.modifierFlags); return event }
            guard !self.store.settings, !self.store.reorganizing, !self.store.isRenaming, self.window.attachedSheet == nil else { return event }
            if event.type == .keyDown {
                if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "a" {
                    if let editor = self.window.firstResponder as? NSTextView, editor.isFieldEditor { return event }
                    self.store.selection = Set(self.store.visible); return nil
                }
                let editor = self.window.firstResponder as? NSTextView
                // 输入法候选词导航及带修饰键的文本编辑交由 AppKit 自行处理。
                let plain = event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
                if plain, editor?.hasMarkedText() != true {
                    // 53: Esc；123–126: 方向键（输入搜索词时左右键留给光标移动）；36/76: Return/Enter。
                    if event.keyCode == 53, self.store.handleEscape() { return nil }
                    if [123, 124, 125, 126].contains(event.keyCode), self.store.query.isEmpty || event.keyCode == 125 || event.keyCode == 126 {
                        self.store.navigateGrid(keyCode: event.keyCode); return nil
                    }
                    if event.keyCode == 36 || event.keyCode == 76 { self.store.activateKeyboardTarget(); return nil }
                }
            } else if !self.store.layout.scrolling {
                if let direction = self.pageWheel.consume(event) {
                    self.store.turnPage(direction)
                }
                return nil
            }
            return event
        }
    }

    @objc func statusClick() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            // 右键临时挂载并弹出菜单后立即清空，确保左键点击始终直接切换启动台。
            let menu = NSApp.mainMenu!.items[0].submenu!
            status.menu = menu
            status.button?.performClick(nil)
            status.menu = nil
        } else {
            toggle()
        }
    }

    @objc func settings() { show(); store.settings = true }
    @objc func quit() { NSApp.terminate(nil) }
}
