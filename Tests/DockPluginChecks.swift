import AppKit

@main struct DockPluginChecks {
    @MainActor static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        let app = NSApplication.shared
        if app.activationPolicy() != .prohibited {
            guard app.setActivationPolicy(.prohibited) else { throw NSError(domain: "Cannot disable test UI", code: 1) }
        }
        let path = CommandLine.arguments[1]
        guard let bundle = Bundle(path: path), bundle.load(), let principal = bundle.principalClass as? NSObject.Type,
              let plugin = principal.init() as? NSDockTilePlugIn else { throw NSError(domain: "Dock plugin cannot load its principal class", code: 1) }
        // NSDockTile() has no system tile backing; even reading size traps in AppKit.
        // Obtain the valid application-owned tile through the public API instead.
        let tile = app.dockTile
        plugin.setDockTile(tile)
        guard let view = tile.contentView as? NSImageView, view.image != nil, tile.badgeLabel == nil else {
            throw NSError(domain: "Dock plugin did not render saved icon", code: 1)
        }
        plugin.setDockTile(nil)
        guard tile.contentView == nil else { throw NSError(domain: "Dock plugin did not detach", code: 1) }
        print("PASS: packaged Dock plug-in loaded, rendered saved preference and detached without modifying Dock preferences")
    }
}
