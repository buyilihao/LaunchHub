// 启动台窗口内统一指针交互层：通过局部 NSEvent 监视器处理图标拖拽、长按卸载、⌘ 框选与背景点击。
// 不参与 AppKit hitTest，从而让原生控件与右键菜单保留各自事件流；投放目标判定位于 DragInteraction+DropTarget.swift。

import AppKit
import SwiftUI

/// 窗口级事件承接视图：统一处理内部拖拽与框选，但不参与 hitTest，确保原生控件和上下文菜单不受干扰。
struct InteractionSurface: NSViewRepresentable {
    let store: Store
    let geometry: LauncherHitGeometry
    var tiles: [String: TileHitArea] {
        get { geometry.tiles }
        nonmutating set { geometry.tiles = newValue }
    }
    var cells: [String: CGRect] {
        get { geometry.cells }
        nonmutating set { geometry.cells = newValue }
    }
    var pageFrames: [Int: CGRect] {
        get { geometry.pageFrames }
        nonmutating set { geometry.pageFrames = newValue }
    }
    var uninstallFrames: [String: CGRect] {
        get { geometry.uninstallFrames }
        nonmutating set { geometry.uninstallFrames = newValue }
    }
    var pageCount: Int
    var identity: GridInteractionIdentity
    let gate: GridInteractionGate
    var gridBounds: CGRect? {
        get { geometry.gridBounds }
        nonmutating set { geometry.gridBounds = newValue }
    }
    var folderBounds: CGRect? {
        get { geometry.folderBounds }
        nonmutating set { geometry.folderBounds = newValue }
    }
    var onMarquee: (CGRect?) -> Void
    var onFolderDrop: (FolderDropReceipt, Layout, CGRect, CGRect) -> Void = { _, _, _, _ in }
    var onReorderDrop: ([String], Layout, CGRect) -> Void = { _, _, _ in }
    var reorderOffsets: [String: CGSize] = [:]
    var controlFrames: [CGRect] {
        get { geometry.controlFrames }
        nonmutating set { geometry.controlFrames = newValue }
    }
    var onBackgroundClick: () -> Void = {}

    init(store: Store, geometry: LauncherHitGeometry, pageCount: Int, identity: GridInteractionIdentity,
         gate: GridInteractionGate, onMarquee: @escaping (CGRect?) -> Void,
         onFolderDrop: @escaping (FolderDropReceipt, Layout, CGRect, CGRect) -> Void = { _, _, _, _ in },
         onReorderDrop: @escaping ([String], Layout, CGRect) -> Void = { _, _, _ in },
         reorderOffsets: [String: CGSize] = [:], onBackgroundClick: @escaping () -> Void = {}) {
        self.store = store
        self.geometry = geometry
        self.pageCount = pageCount
        self.identity = identity
        self.gate = gate
        self.onMarquee = onMarquee
        self.onFolderDrop = onFolderDrop
        self.onReorderDrop = onReorderDrop
        self.reorderOffsets = reorderOffsets
        self.onBackgroundClick = onBackgroundClick
    }

    init(store: Store, tiles: [String: TileHitArea], cells: [String: CGRect], pageFrames: [Int: CGRect],
         uninstallFrames: [String: CGRect], pageCount: Int, identity: GridInteractionIdentity,
         gate: GridInteractionGate, gridBounds: CGRect?, folderBounds: CGRect? = nil,
         onMarquee: @escaping (CGRect?) -> Void,
         onFolderDrop: @escaping (FolderDropReceipt, Layout, CGRect, CGRect) -> Void = { _, _, _, _ in },
         onReorderDrop: @escaping ([String], Layout, CGRect) -> Void = { _, _, _ in },
         reorderOffsets: [String: CGSize] = [:], controlFrames: [CGRect] = [],
         onBackgroundClick: @escaping () -> Void = {}) {
        self.init(store: store,
                  geometry: LauncherHitGeometry(tiles: tiles, cells: cells, pageFrames: pageFrames,
                                                uninstallFrames: uninstallFrames, gridBounds: gridBounds,
                                                folderBounds: folderBounds, controlFrames: controlFrames),
                  pageCount: pageCount, identity: identity, gate: gate, onMarquee: onMarquee,
                  onFolderDrop: onFolderDrop, onReorderDrop: onReorderDrop,
                  reorderOffsets: reorderOffsets, onBackgroundClick: onBackgroundClick)
    }

    /// 校验当前视图上下文与 Store 一致且交互门控已就绪。
    var permitsGridInteraction: Bool {
        identity == GridInteractionIdentity(store: store) && gate.permits(identity, presented: store.presented)
    }

    /// 动画或页面切换未落定时拦截网格区域指针，防止误触过时几何。
    func blocksGridPointer(at point: CGPoint) -> Bool {
        !permitsGridInteraction && (gridBounds?.contains(point) == true ||
            tiles.values.contains(where: { $0.contains(point) }) || uninstallFrames.values.contains(where: { $0.contains(point) }))
    }

    func isBackground(at point: CGPoint) -> Bool {
        // 空搜索结果没有可落定的页面，但点击其空白背景仍应关闭启动台。
        store.presented && gate.presentationReady && gate.containerReady && identity == GridInteractionIdentity(store: store) &&
            !blocksGridPointer(at: point) && !controlFrames.contains(where: { $0.contains(point) }) &&
            !tiles.values.contains(where: { $0.contains(point) }) &&
            !uninstallFrames.values.contains(where: { $0.contains(point) }) &&
            folderBounds?.contains(point) != true
    }

    func makeNSView(context: Context) -> Surface { let view = Surface(); view.config = self; return view }
    func updateNSView(_ view: Surface, context: Context) { view.config = self }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.stop() }

    /// 挂载在 NSWindow 上的透明事件监视视图（翻转坐标系以对齐 SwiftUI 坐标，hitTest 恒返回 nil）。
    final class Surface: NSView {
        var config: InteractionSurface?
        var monitor: Any?
        var origin: CGPoint?
        var source: String?
        var sourceIdentity: GridInteractionIdentity?
        var sourceIconFrame: CGRect?
        var exitedFolder: String?
        var marquee = false
        var moved = false
        var edgeTarget: Int?
        var initialSelection: Set<String> = []
        var longPressTimer: Timer?
        var longPressTriggered = false
        var consumedBackgroundClick = false
        var backgroundClick = false

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow(); stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        /// 仅处理当前窗口的鼠标与 Escape 键事件；弹窗、设置页或重命名期间直接透传并重置会话。
        func handle(_ event: NSEvent) -> NSEvent? {
            guard let config, event.window === window else { return event }
            let store = config.store
            // 指针会话进行中按 Escape（keyCode 53）时立即取消拖拽与卸载模式。
            if event.type == .keyDown, event.keyCode == 53, origin != nil {
                reset(); store.cancelDrag(); store.endUninstallMode(); return nil
            }
            guard !store.settings, !store.reorganizing, !store.isRenaming, store.uninstallRequest == nil,
                  store.error == nil, window?.attachedSheet == nil, NSApp.modalWindow == nil else {
                reset(); return event
            }
            let point = convert(event.locationInWindow, from: nil)
            if event.type == .leftMouseDown {
                return handleMouseDown(event, at: point, config: config, store: store)
            }
            if consumedBackgroundClick {
                if event.type == .leftMouseUp { reset() }
                return nil
            }
            guard let origin else { return event }
            if event.type == .leftMouseDragged {
                handleMouseDragged(at: point, origin: origin, config: config, store: store)
                return nil
            }
            if event.type == .leftMouseUp {
                finishPointer(at: point, modifiers: event.modifierFlags); return nil
            }
            return event
        }

        private func handleMouseDown(_ event: NSEvent, at point: CGPoint, config: InteractionSurface, store: Store) -> NSEvent? {
            reset()
            if config.controlFrames.contains(where: { $0.contains(point) }) { return event }
            if config.blocksGridPointer(at: point) { consumedBackgroundClick = true; return nil }
            if store.uninstallMode, config.uninstallFrames.values.contains(where: { $0.contains(point) }) { return event }
            if let id = config.tiles.first(where: { $0.value.contains(point) })?.key {
                origin = point; source = id; sourceIdentity = config.identity
                sourceIconFrame = config.tiles[id]?.regions.first
                if store.apps[id] != nil, store.canUninstall(id),
                   event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
                    scheduleLongPressUninstall(for: id)
                }
                return nil
            }
            // 避开顶部搜索栏（y <= 105）与底部页码指示器（底部 70 pt），在中间内容区处理退出卸载模式与 ⌘ 框选。
            if store.uninstallMode, point.y > 105, point.y < bounds.height - 70 {
                store.endUninstallMode(); consumedBackgroundClick = true; return nil
            }
            if event.modifierFlags.contains(.command), point.y > 105, point.y < bounds.height - 70 {
                origin = point; sourceIdentity = config.identity; marquee = true; initialSelection = store.selection; return nil
            }
            // 嵌套的 NSHostingView 各自管理手势树；在此与图标输入一并处理背景点击，
            // 避免依赖跨页面/容器宿主边界的点击事件冒泡。
            if bounds.contains(point), config.isBackground(at: point) {
                origin = point; sourceIdentity = config.identity; backgroundClick = true; return nil
            }
            return event
        }

        /// 无修饰键按住应用图标 0.65 秒且未发生拖拽位移时，进入长按卸载抖动模式。
        private func scheduleLongPressUninstall(for id: String) {
            let timer = Timer(timeInterval: 0.65, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let current = self.config, self.origin != nil, !self.moved,
                          self.source == id, self.window?.isKeyWindow == true, self.window?.isVisible == true,
                          self.sourceIdentity == current.identity, current.permitsGridInteraction,
                          current.store.currentItems.contains(id), current.store.canUninstall(id) else { return }
                    self.longPressTriggered = current.store.beginLongPressUninstall()
                }
            }
            longPressTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        /// 指针位移达到 5 pt 阈值后，按会话类型推进背景点击取消、框选多选或图标拖拽。
        private func handleMouseDragged(at point: CGPoint, origin: CGPoint, config: InteractionSurface, store: Store) {
            if backgroundClick {
                if hypot(point.x - origin.x, point.y - origin.y) >= 5 { moved = true }
            } else if marquee {
                guard config.permitsGridInteraction, sourceIdentity == config.identity else { config.onMarquee(nil); return }
                let rect = CGRect(x: min(origin.x, point.x), y: min(origin.y, point.y),
                                  width: abs(point.x - origin.x), height: abs(point.y - origin.y))
                config.onMarquee(rect)
                store.selection = initialSelection.union(config.tiles.filter { $0.value.intersects(rect) }.keys)
            } else if let source {
                if !moved, hypot(point.x - origin.x, point.y - origin.y) >= 5 {
                    guard config.permitsGridInteraction, sourceIdentity == config.identity else { return }
                    longPressTimer?.invalidate(); longPressTimer = nil
                    moved = true
                    guard store.beginDrag(source) else { return }
                    store.dragIconSize = sourceIconFrame?.width ?? 0
                }
                if store.canDrop, let frame = sourceIconFrame {
                    store.dragPoint = Self.dragCenter(icon: frame, origin: origin, pointer: point)
                    updateDestination(point)
                }
            }
        }

        /// 鼠标抬起时收尾：按状态分别触发背景关闭、拖拽投放（重排/入夹）或单击激活/⌘ 多选切换。
        func finishPointer(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
            guard let config else { reset(); return }
            let store = config.store
            if backgroundClick {
                if !moved, let origin, hypot(point.x - origin.x, point.y - origin.y) < 5,
                   bounds.contains(point), sourceIdentity == config.identity, config.isBackground(at: point) {
                    config.onBackgroundClick()
                }
            } else if moved {
                if updateDestination(point, releasing: true) {
                    let destination = store.dropIntent?.target.flatMap { config.tiles[$0]?.regions.first }
                    let center = store.dragPoint
                    let size = store.dragIconSize
                    store.finishDrop(beforeReordering: { moving, candidate in
                        if let center, size > 0 {
                            config.onReorderDrop(moving, candidate,
                                CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size))
                        }
                    }) { receipt, candidate in
                        if let destination, let center, size > 0 {
                            config.onFolderDrop(receipt, candidate,
                                CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size), destination)
                        }
                    }
                } else { store.cancelDrag() }
            } else if let source, !longPressTriggered, config.permitsGridInteraction, sourceIdentity == config.identity, config.tiles[source]?.contains(point) == true {
                if modifiers.contains(.command) {
                    if !store.selection.insert(source).inserted { store.selection.remove(source) }
                } else { store.activate(source) }
            }
            reset()
        }

        func reset() {
            longPressTimer?.invalidate(); longPressTimer = nil; longPressTriggered = false
            consumedBackgroundClick = false; backgroundClick = false
            origin = nil; source = nil; sourceIdentity = nil; sourceIconFrame = nil
            exitedFolder = nil; marquee = false; moved = false; edgeTarget = nil
            config?.onMarquee(nil)
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            reset()
        }
    }
}
