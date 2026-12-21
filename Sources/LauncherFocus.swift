// 启动台窗口焦点协调器：管理显式唤起获焦、内部失焦恢复与应用失活自动收起。
// 与 AppKit 窗口回调解耦，通过注入状态查询与动作闭包保证焦点竞态逻辑可独立测试。

import Foundation

/// 显式展示时获取焦点；应用内部的 key window 变化可尝试恢复焦点，
/// 但应用失活时应将控制权交还给其他应用并收起启动台。
@MainActor final class LauncherFocus {
    struct State {
        var visible: Bool
        var hidden: Bool
        var active: Bool
        var launcherIsKey: Bool
        var otherWindowIsKey: Bool
        var hasDialog: Bool
    }
    private(set) var requested = false
    private var queued = false
    private let state: () -> State
    private let activate: () -> Void
    private let makeKey: () -> Void
    private let dismiss: () -> Void
    private let enqueue: (@escaping () -> Void) -> Void

    init(state: @escaping () -> State, activate: @escaping () -> Void,
         makeKey: @escaping () -> Void, dismiss: @escaping () -> Void,
         enqueue: @escaping (@escaping () -> Void) -> Void = { work in DispatchQueue.main.async { work() } }) {
        self.state = state; self.activate = activate; self.makeKey = makeKey; self.dismiss = dismiss; self.enqueue = enqueue
    }
    func begin() {
        requested = true
        let current = state()
        guard current.visible, !current.hidden else { return }
        if !current.active { activate() }
        restoreKey(current)
    }
    func end() { requested = false }
    func resignActive() {
        guard requested else { return }
        requested = false
        if state().visible { dismiss() }
    }
    func scheduleRecovery() {
        guard requested, !queued else { return }
        queued = true
        enqueue { [weak self] in
            guard let self else { return }
            self.queued = false
            self.recover()
        }
    }
    func recover() {
        guard requested else { return }
        let current = state()
        // 已排队的 resign-key 回调可能早于 didResignActive 执行；恢复流程绝不能重新激活应用，
        // 否则点击 Dock 中的其他应用时会在竞态中把焦点抢回。
        guard current.visible, !current.hidden, current.active else { return }
        restoreKey(current)
    }
    private func restoreKey(_ current: State) {
        if !current.launcherIsKey, !current.otherWindowIsKey, !current.hasDialog { makeKey() }
    }
}
