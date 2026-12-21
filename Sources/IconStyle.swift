// 启动台应用图标样式枚举与配置读取工具，供主应用与 DockTilePlugin 跨进程共享。
import Foundation

/// 可选应用图标风格，包含跨进程变更通知名及兼容旧配置的默认读取逻辑。
enum IconStyle: String, Codable, CaseIterable, Identifiable {
    case original, brand, classic, rocket
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "回到启动台"
        case .brand: return "时空之门"
        case .classic: return "经典"
        case .rocket: return "火箭"
        }
    }
    static let changed = Notification.Name("local.back2launch.Back2Launchpad.IconChanged")
    /// 全新安装及不含 iconStyle 字段的旧版布局默认使用经典网格图标（.classic）。
    static func read(from url: URL) throws -> IconStyle {
        if !FileManager.default.fileExists(atPath: url.path) { return .classic }
        struct Preference: Decodable { let iconStyle: IconStyle? }
        return try JSONDecoder().decode(Preference.self, from: Data(contentsOf: url)).iconStyle ?? .classic
    }
}
