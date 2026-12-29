import AppKit
import Combine

@main struct PerformanceChecks {
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do {
            let root = URL(fileURLWithPath: CommandLine.arguments[1])
            try projections(root)
            try publications(root)
            try appearanceEditing(root)
            try folderArtwork(root)
            try scanning(root)
            print("PASS: projection invalidation, drag isolation, selective folder previews, unchanged scans, discovery/removal and persistence")
        } catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func publications(_ root: URL) throws {
        let store = Store(stateURL: root.appendingPathComponent("publications.json"))
        var publications = 0
        let observation = store.objectWillChange.sink { publications += 1 }
        for _ in 0..<100 { store.updateModifiers([]); store.selection = [] }
        try check(publications == 0, "unchanged modifiers and empty selection must not publish")
        store.selection = ["/Applications/A.app"]
        try check(publications == 1, "a changed selection publishes once")
        publications = 0
        for _ in 0..<100 { store.selection = ["/Applications/A.app"] }
        try check(publications == 0, "unchanged nonempty marquee selection must not publish or clear an already empty focus")
        store.keyboardFocus = "/Applications/A.app"
        publications = 0
        store.selection = store.selection
        try check(store.keyboardFocus == nil && publications == 1, "selection still clears an actual keyboard focus")
        publications = 0
        store.updateModifiers(.option)
        store.updateModifiers([.option, .capsLock])
        store.updateModifiers([.option, .command])
        store.updateModifiers(.shift)
        try check(publications == 2 && !store.uninstallMode, "only changes in the effective Option state publish")
        store.selection = []
        publications = 0
        for _ in 0..<20 {
            store.cancelDrag()
            store.returnToHome()
            store.closeFolder()
            store.recordHidden(at: 10)
            store.prepareForPresentation(at: 20)
        }
        try check(publications == 0, "clean presentation reset, cancelDrag, returnToHome and closeFolder must not publish")
        withExtendedLifetime(observation) {}
        print("PASS: 100 repeated modifier/selection assignments and clean presentation resets each produce zero Store publications")
    }
    @MainActor static func appearanceEditing(_ root: URL) throws {
        let url = root.appendingPathComponent("appearance.json")
        let store = Store(stateURL: url)
        store.layout.iconSize = 100; store.layout.dimming = 0.25
        store.save()
        let original = try Data(contentsOf: url)
        var layouts = 0
        let observation = store.$layout.dropFirst().sink { _ in layouts += 1 }
        for value in 41...140 { try store.previewAppearance(.iconSize, value: Double(value)) }
        try store.previewAppearance(.dimming, value: 0.45)
        try check(store.iconSize == 140 && store.dimming == 0.45 && store.layout.iconSize == 100 && store.layout.dimming == 0.25,
                  "continuous controls preview without changing the saved layout")
        try check(layouts == 0 && (try Data(contentsOf: url)) == original, "a slider drag neither publishes layout nor writes the file")
        // A different setting can save during a preview without persisting that draft.
        try check(store.change { $0.hideNames = true }, "another setting can be committed")
        let during = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url))
        try check(during.iconSize == 100 && during.dimming == 0.25 && during.hideNames, "unrelated saves do not leak appearance drafts")
        layouts = 0
        try check(store.commitAppearancePreviews(), "drag completion saves the final values")
        try check(layouts == 1 && store.layout.iconSize == 140 && store.layout.dimming == 0.45 && store.layout.hideNames,
                  "one commit publishes the final appearance while preserving other changes")
        let inode = try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber
        try check(store.commitAppearancePreviews(), "closing settings after drag completion is idempotent")
        try check(layouts == 1 && inode == (try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber),
                  "repeated completion must not replace the saved file")
        try check(Store(stateURL: url).layout == store.layout, "reopening reads the final values")
        do { try store.previewAppearance(.dimming, value: .nan); throw LayoutError.invalid("invalid preview accepted") }
        catch LayoutError.invalid(let message) { try check(message != "invalid preview accepted", "invalid appearance must fail") }
        try store.previewAppearance(.iconSize, value: 80)
        store.cancelAppearancePreviews()
        try check(store.iconSize == 140, "canceling a draft restores the committed appearance")
        let blocked = root.appendingPathComponent("appearance-blocked")
        try Data("occupied".utf8).write(to: blocked)
        let failure = Store(stateURL: blocked.appendingPathComponent("layout.json"))
        failure.layout.iconSize = 100
        try failure.previewAppearance(.iconSize, value: 120)
        try check(!failure.commitAppearancePreviews() && failure.error != nil && failure.layout.iconSize == 100 && failure.iconSize == 120,
                  "a failed save stays failed, retains the draft for retry, and never publishes it as saved")
        try FileManager.default.removeItem(at: blocked)
        try check(failure.commitAppearancePreviews() && failure.layout.iconSize == 120, "correcting the filesystem failure allows saving the retained draft")
        try store.previewAppearance(.iconSize, value: 110)
        var invalidBackup = Layout(); invalidBackup.columns = 0
        do { try store.commitImport(invalidBackup); throw LayoutError.invalid("invalid backup accepted") }
        catch LayoutError.invalid(let message) { try check(message != "invalid backup accepted", "invalid backup must fail") }
        try check(store.iconSize == 110 && store.layout.iconSize == 140, "failed import keeps the existing appearance draft")
        var backup = Layout(); backup.iconSize = 85; backup.dimming = 0.4
        try store.commitImport(backup)
        try check(store.iconSize == 85 && store.dimming == 0.4 && store.commitAppearancePreviews(), "successful import discards the previous layout's drafts")
        try check(store.layout.iconSize == 85, "finishing settings cannot overwrite imported appearance with an old draft")
        let deadline = Date().addingTimeInterval(30)
        while store.scanning && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.005)) }
        try check(!store.scanning && store.error == nil, "import scan completes without an error")
        withExtendedLifetime(observation) {}
        print("PASS: live appearance drafts, one final save, unrelated saves, repeated completion, cancellation, invalid values and failed-save retry")
    }
    @MainActor static func folderArtwork(_ root: URL) throws {
        let store = Store(stateURL: root.appendingPathComponent("artwork.json"))
        let ids = (0..<12).map { "/Applications/Artwork\($0).app" }
        store.apps = Dictionary(uniqueKeysWithValues: ids.map { ($0, Application(id:$0, name:$0, icon:NSImage(size:NSSize(width:32,height:32)), searchText:$0)) })
        let first = Folder(name:"First",apps:Array(ids.prefix(11)))
        let second = Folder(name:"Second",apps:[ids[11]])
        store.layout.folders=[first,second]
        let original=store.folderIcon(first.id), other=store.folderIcon(second.id)
        store.layout.folders[0].apps.removeLast()
        try check(store.folderIcon(first.id) === original && store.folderIcon(second.id) === other, "tenth/later member changes do not redraw either preview")
        store.layout.folders[0].name="Renamed"
        store.layout.hidden.insert(ids[10])
        store.apps[ids[0]]?.name="Updated name"
        try check(store.folderIcon(first.id) === original, "names and non-preview hidden entries do not invalidate pixels")
        store.layout.hidden.insert(ids[0])
        let hidden=store.folderIcon(first.id)
        try check(hidden !== original && store.folderIcon(second.id) === other, "hiding preview member redraws only that folder")
        store.apps[ids[1]]?.icon=NSImage(size:NSSize(width:64,height:64))
        try check(store.folderIcon(first.id) !== hidden, "updated visible app icon invalidates preview")
        let updated=store.folderIcon(first.id)
        store.apps[ids[1]]?.iconModified=Date()
        try check(store.folderIcon(first.id) !== updated, "changed file revision redraws even if IconServices reuses the NSImage object")
        let revised=store.folderIcon(first.id)
        store.apps[ids[1]]?.iconRevision += 1
        let eventRevised=store.folderIcon(first.id)
        try check(eventRevised !== revised, "a content event redraws with the same image identity and directory modification date")
        store.layout.folders[0].apps.swapAt(1,2)
        try check(store.folderIcon(first.id) !== eventRevised, "preview member reorder invalidates pixels")

        let released = Store(stateURL: root.appendingPathComponent("artwork-release.json"))
        let member = "/Applications/Released.app", releaseFolder = Folder(name: "Release", apps: ["/Applications/Released.app"])
        released.layout.folders = [releaseFolder]
        weak var removedImage: NSImage?
        autoreleasepool {
            released.apps[member] = Application(id: member, name: "Released", icon: NSImage(size: NSSize(width: 32, height: 32)), searchText: "Released")
            removedImage = released.apps[member]?.icon
            _ = released.folderIcon(releaseFolder.id)
            released.apps.removeValue(forKey: member)
        }
        try check(removedImage == nil, "an unvisited folder preview must not retain a removed application's image")
        weak var replacedImage: NSImage?
        var beforeReplacement: NSImage!
        autoreleasepool {
            released.apps[member] = Application(id: member, name: "Released", icon: NSImage(size: NSSize(width: 32, height: 32)), searchText: "Released")
            replacedImage = released.apps[member]?.icon
            beforeReplacement = released.folderIcon(releaseFolder.id)
            released.apps[member]?.icon = NSImage(size: NSSize(width: 64, height: 64))
        }
        try check(replacedImage == nil, "an unvisited folder preview must not retain a replaced application's image")
        try check(released.folderIcon(releaseFolder.id) !== beforeReplacement, "a released member signature still detects the replacement on the next visit")
        let afterReplacement = released.folderIcon(releaseFolder.id)
        try check(released.folderIcon(releaseFolder.id) === afterReplacement, "unchanged weak image signatures reuse the preview")
        print("PASS: folder signatures release removed/replaced images immediately and retain revision/identity invalidation")
    }
    @MainActor static func projections(_ root: URL) throws {
        let store = Store(stateURL: root.appendingPathComponent("projection.json"))
        let ids = (0..<14).map { "/Applications/Perf\($0).app" }
        store.apps = Dictionary(uniqueKeysWithValues: ids.map { ($0, Application(id:$0, name:$0, icon:NSImage(), searchText:$0)) })
        store.layout.order = ids; store.layout.columns=3; store.layout.rows=2; store.layout.sort="custom"
        try check(store.visible == ids && store.displayedPages.count == 3, "initial projection")
        store.page=2
        try check(store.currentItems == Array(ids.suffix(2)), "page change reads cached membership with new page")
        store.layout.hidden.insert(ids[0])
        try check(store.visible == Array(ids.dropFirst()) && store.displayedPages[0] == Array(ids[1...6]), "hidden invalidates both projections")
        store.layout.rows=3
        try check(store.displayedPages.count == 2, "capacity invalidates pages")
        let folder=Folder(name:"工具",apps:Array(ids[1...3]))
        store.layout.folders=[folder];store.layout.order=[folder.id]+Array(ids[4...])
        store.openFolder=folder.id;store.page=0
        try check(store.currentItems == Array(ids[1...3]), "folder context")
        store.layout.folders[0].apps.reverse()
        try check(store.currentItems == Array(ids[1...3].reversed()), "folder reorder")
        store.layout.aliases[ids[1]]="飞行控制器"
        store.query="feixing"
        try check(store.visible == [ids[1]], "alias pinyin search")
        store.layout.aliases[ids[1]]="新名字"
        try check(store.visible.isEmpty && store.displayedPages.isEmpty, "rename invalidates search")
        store.query="Perf0"
        try check(store.visible.isEmpty, "hidden excluded from search")
        store.layout.showHiddenInSearch=true
        try check(store.visible == [ids[0]], "hidden search setting")
        store.apps.removeValue(forKey:ids[0])
        try check(store.visible.isEmpty, "app removal invalidates search")
        store.query="";store.openFolder=nil;store.layout.sort="used"
        store.layout.lastOpened[ids[5]]=Date()
        try check(store.visible.first == ids[5], "usage sorting")
        store.layout.descending=true
        try check(store.visible.last == ids[5], "descending sorting")
        var rootEvents=0;var dragEvents=0
        let a=store.objectWillChange.sink { rootEvents += 1 }
        let b=store.dragVisual.objectWillChange.sink { dragEvents += 1 }
        for i in 0..<100 { store.dragPoint=CGPoint(x:i,y:i) }
        store.dragPoint=CGPoint(x:99,y:99)
        try check(rootEvents == 0 && dragEvents == 100, "pointer updates must only invalidate the dragged sprite; identical points do not publish")
        a.cancel();b.cancel()
    }
    @MainActor static func scanning(_ root: URL) throws {
        let source=root.appendingPathComponent("Apps")
        try FileManager.default.createDirectory(at:source,withIntermediateDirectories:true)
        func makeApp(_ name:String) throws -> String {
            let app=source.appendingPathComponent("\(name).app")
            let contents=app.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at:contents,withIntermediateDirectories:true)
            let info:[String:Any] = ["CFBundleName":name,"CFBundleIdentifier":"local.test.\(name)","CFBundlePackageType":"APPL"]
            try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:contents.appendingPathComponent("Info.plist"))
            return app.resolvingSymlinksInPath().path
        }
        let first=try makeApp("PerfFirst")
        let store=Store(stateURL:root.appendingPathComponent("scan.json"))
        store.layout.sources=[source.path]
        store.save()
        func scan() throws {
            let start=Date();store.scan()
            while store.scanning {
                guard Date().timeIntervalSince(start)<30 else { throw LayoutError.invalid("scan timeout") }
                RunLoop.current.run(until:Date().addingTimeInterval(0.005))
            }
            if let error=store.error { throw LayoutError.invalid(error) }
        }
        try scan()
        let systemApps = Set(store.apps.keys).subtracting([first])
        try check(store.apps[first] != nil && store.visible.contains(first), "discover real fixture bundle alongside default sources")
        let originalImage=store.apps[first]!.icon
        let before=try store.stateURL.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
        var appEvents=0;var layoutEvents=0
        let a=store.$apps.dropFirst().sink { _ in appEvents += 1 }
        let b=store.$layout.dropFirst().sink { _ in layoutEvents += 1 }
        try scan()
        let after=try store.stateURL.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
        try check(appEvents==0 && layoutEvents==0 && before==after, "unchanged scan must not publish or rewrite")
        try check(store.apps[first]!.icon === originalImage, "reuse unchanged icon")
        let second=try makeApp("PerfSecond")
        try scan()
        try check(appEvents==1 && layoutEvents==1 && Set(store.visible)==systemApps.union([first,second]), "new app publishes and reconciles")
        try FileManager.default.removeItem(atPath:first)
        try scan()
        try check(Set(store.apps.keys)==systemApps.union([second]) && Set(store.visible)==systemApps.union([second]), "removed app disappears from cached projection")
        let saved=try JSONDecoder().decode(Layout.self,from:Data(contentsOf:store.stateURL))
        try check(saved==store.layout, "saved reconciliation matches model")
        a.cancel();b.cancel()
    }
}
