import AppKit
import Combine

@main struct PerformanceProbe {
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let store = Store(stateURL: root.appendingPathComponent("probe-layout.json"))
        func scan(_ label: String) throws {
            let begin = ProcessInfo.processInfo.systemUptime
            store.scan()
            while store.scanning {
                guard ProcessInfo.processInfo.systemUptime - begin < 60 else { throw LayoutError.invalid("scan timed out") }
                RunLoop.current.run(until: Date().addingTimeInterval(0.005))
            }
            if let error = store.error { throw LayoutError.invalid(error) }
            print("\(label)_ms=\((ProcessInfo.processInfo.systemUptime-begin)*1000) apps=\(store.apps.count)")
        }
        try scan("initial_scan")
        var appsEvents=0; var layoutEvents=0
        let a=store.$apps.dropFirst().sink { _ in appsEvents += 1 }
        let l=store.$layout.dropFirst().sink { _ in layoutEvents += 1 }
        let before=try store.stateURL.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
        try scan("unchanged_scan")
        let after=try store.stateURL.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
        print("unchanged_scan apps_events=\(appsEvents) layout_events=\(layoutEvents) wrote_file=\(before != after)")
        a.cancel();l.cancel()
        func measure(_ label:String, _ body:()->Int) {
            let begin=ProcessInfo.processInfo.systemUptime
            let checksum=body()
            print("\(label)_ms=\((ProcessInfo.processInfo.systemUptime-begin)*1000) checksum=\(checksum)")
        }
        measure("projection_2000") {
            var sum=0
            for i in 0..<2000 {
                store.page=i%2
                sum += store.visible.count + store.displayedPages.count + store.currentItems.count
            }
            return sum
        }
        store.query="a"
        measure("search_projection_2000") {
            var sum=0
            for _ in 0..<2000 { sum += store.visible.count + store.displayedPages.count + store.currentItems.count }
            return sum
        }
        store.query=""
        let begin=ProcessInfo.processInfo.systemUptime
        let icons=try IconStyle.allCases.flatMap { style in try IconAppearance.allCases.map { try LauncherIcon.image(style, appearance: $0) } }
        for icon in icons { var rect=CGRect(x:0,y:0,width:512,height:512); _=icon.cgImage(forProposedRect:&rect,context:nil,hints:nil) }
        print("six_icons_ms=\((ProcessInfo.processInfo.systemUptime-begin)*1000)")
    }
}
