import AppKit

@main struct LauncherMenuBarChecks {
    static func check(_ value: Bool, _ message: String) throws {
        guard value else { throw LayoutError.invalid(message) }
    }
    @MainActor static func main() {
        do { try run(); print("PASS: menu-bar visibility, repeated requests and failed restoration") }
        catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
    @MainActor static func run() throws {
        var menuAlphas: [Float] = []
        var failMenuRestore = false
        let menuBar = LauncherMenuBar(apply: { alpha in
            if failMenuRestore { throw LayoutError.invalid("menu restore failure") }
            menuAlphas.append(alpha)
        })
        try menuBar.setHidden(false)
        try menuBar.setHidden(true)
        try menuBar.setHidden(true)
        try check(menuAlphas == [0], "重复显示启动台不能反复更新系统菜单栏")
        try menuBar.setHidden(true, force: true)
        try check(menuAlphas == [0, 0], "窗口激活或切换空间时强制重施可重新隐藏被系统重置的菜单栏")
        failMenuRestore = true
        do {
            try menuBar.setHidden(false)
            throw LayoutError.invalid("菜单栏恢复失败不能被吞掉")
        } catch {
            try check(error.localizedDescription == "menu restore failure" && menuBar.hidden, "恢复失败必须保留失败语义和待恢复状态")
        }
        failMenuRestore = false
        try menuBar.setHidden(false)
        try check(menuAlphas == [0, 0, 1] && !menuBar.hidden, "收起后恢复系统菜单栏")
    }
}
