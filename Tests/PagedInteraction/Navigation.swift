import AppKit
import Combine
import SwiftUI

extension PagedInteractionChecks {
    @MainActor static func navigation(_ fixture: PagedInteractionFixture) throws {
        let store = fixture.store, paths = fixture.paths, window = fixture.window
        for page in [0, 1, 2, 0] { try fixture.verifyPage(page) }
        store.page = 1; fixture.settle()
        store.keyboardFocus = paths[11]; fixture.settle()
        store.presented = false; window.orderOut(nil); fixture.settle()
        try check(store.page == 1 && store.keyboardFocus == paths[11], "隐藏窗口不销毁分页或键盘焦点")
        window.makeKeyAndOrderFront(nil); store.presented = true; fixture.settle()
        try check(store.page == 1 && store.keyboardFocus == paths[11] && fixture.surface(window.contentView!)?.config?.permitsGridInteraction == true,
                  "再次显示保留原页和焦点并恢复交互")
        store.keyboardFocus = nil
        // Interrupt several slides before completion. The last page must retain
        // its real native targets after older animation callbacks arrive.
        for page in [2, 1, 2, 0] {
            store.page = page
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
        try fixture.verifyPage(0)
    }
}
