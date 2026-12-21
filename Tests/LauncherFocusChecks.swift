import Foundation

@main struct LauncherFocusChecks {
    @MainActor static func main() {
        var state = LauncherFocus.State(visible: true, hidden: false, active: false,
                                       launcherIsKey: false, otherWindowIsKey: false, hasDialog: false)
        var events: [String] = []
        var pending: [() -> Void] = []
        let focus = LauncherFocus(state: { state }, activate: { events.append("activate") },
                                  makeKey: { events.append("key") }, dismiss: { events.append("dismiss") },
                                  enqueue: { pending.append($0) })
        func check(_ condition: Bool, _ message: String) {
            guard condition else { fputs("FAIL: \(message)\n", stderr); exit(1) }
        }
        func drain() { let work = pending; pending = []; work.forEach { $0() } }
        focus.begin()
        check(events == ["activate", "key"], "Opening presentation must acquire application and window focus")
        events = []; state.active = true; state.launcherIsKey = true
        focus.scheduleRecovery(); drain()
        check(events.isEmpty, "Already focused presentation must not repeatedly activate")
        state.active = false; state.launcherIsKey = false
        focus.scheduleRecovery(); focus.scheduleRecovery()
        check(pending.count == 1, "App and window notifications must coalesce")
        drain()
        check(events.isEmpty, "Resign-key callback before deactivation must not reactivate over a Dock app")
        focus.scheduleRecovery(); focus.resignActive(); drain()
        check(events == ["dismiss"] && !focus.requested, "External activation dismisses the launcher and cancels queued recovery")
        events = []; focus.resignActive(); state.active = true; focus.scheduleRecovery(); drain()
        check(events.isEmpty, "Repeated deactivation or stale activation cannot reopen a dismissed launcher")
        focus.begin()
        check(events == ["key"], "Explicit reopen restores key focus")
        events = []; focus.scheduleRecovery(); focus.end(); focus.resignActive(); drain()
        check(events.isEmpty, "Queued recovery must not steal focus after dismissal or application launch")
        state.active = true; state.hasDialog = true; state.otherWindowIsKey = true
        focus.begin()
        check(events.isEmpty, "Settings sheet and modal dialog must retain their key window")
        state.active = false; focus.scheduleRecovery(); drain()
        check(events.isEmpty, "A dialog must not cause recovery to steal focus from another app")
        events = []; state.active = true; state.hasDialog = false
        focus.scheduleRecovery(); drain()
        check(events.isEmpty, "Another app-owned key window must retain focus")
        state.otherWindowIsKey = false; focus.scheduleRecovery(); drain()
        check(events == ["key"], "After the dialog closes, restore the launcher key window")
        events = []; state.active = false; state.hidden = true
        focus.scheduleRecovery(); drain()
        check(events.isEmpty, "Explicitly hidden application must remain hidden")
        state.hidden = false; state.visible = false
        focus.scheduleRecovery(); drain()
        check(events.isEmpty, "An ordered-out window must not be shown by a stale focus notification")
        print("PASS: explicit opening focus, Dock/external activation dismissal, queued-event races, reopen, internal dialogs, hidden windows")
    }
}
