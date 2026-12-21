import AppKit
import Combine
import SwiftUI

extension PagedInteractionChecks {
    @MainActor static func marquee(_ fixture: PagedInteractionFixture) throws {
        let store = fixture.store, paths = fixture.paths, window = fixture.window
        guard let marqueeOwner = fixture.surface(window.contentView!), let marqueeConfig = marqueeOwner.config,
              let viewport = marqueeConfig.gridBounds, let firstIcon = marqueeConfig.tiles[paths[0]]?.regions.first else {
            throw LayoutError.invalid("缺少真实框选区域")
        }
        func marqueeEvent(_ type: NSEvent.EventType, _ point: CGPoint) throws {
            guard let event = NSEvent.mouseEvent(with: type, location: marqueeOwner.convert(point, to: nil), modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { throw LayoutError.invalid("无法创建框选事件") }
            try check(marqueeOwner.handle(event) == nil, "框选事件应由网格处理")
        }
        try marqueeEvent(.leftMouseDown, CGPoint(x: viewport.minX + 1, y: max(106, viewport.minY + 1)))
        var selectionPublications = 0
        let selectionObserver = store.objectWillChange.sink { selectionPublications += 1 }
        for step in 0..<10 {
            try marqueeEvent(.leftMouseDragged, CGPoint(x: firstIcon.minX + 5 + Double(step), y: firstIcon.midY))
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        try check(store.selection == [paths[0]] && selectionPublications == 1, "真实框选在成员不变时只移动框，不重复发布选集或焦点")
        selectionObserver.cancel()
        try marqueeEvent(.leftMouseUp, CGPoint(x: firstIcon.minX + 14, y: firstIcon.midY))
        store.selection = []; fixture.settle()
    }
}
