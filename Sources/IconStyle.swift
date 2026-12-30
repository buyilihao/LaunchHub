// 启动台应用图标样式与明暗外观配置，供主应用与 DockTilePlugin 跨进程共享。
import Foundation

/// 应用图标适配的界面外观。
enum IconAppearance: String, CaseIterable, Hashable {
    case light, dark
}

/// 可选应用图标风格，包含跨进程变更通知名及兼容旧配置的默认读取逻辑。
enum IconStyle: String, CaseIterable, Identifiable {
    case classic, apps, rocket
    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: return "经典"
        case .apps: return "应用"
        case .rocket: return "火箭"
        }
    }
    /// 返回指定外观下的图标素材名（不含扩展名）；火箭图标深浅共用同一素材。
    func assetName(for appearance: IconAppearance) -> String {
        switch self {
        case .classic: return appearance == .dark ? "classic_dark" : "classic"
        case .apps: return appearance == .dark ? "apps_dark" : "apps"
        case .rocket: return "rocket"
        }
    }
    static let changed = Notification.Name("local.back2launch.Back2Launchpad.IconChanged")
    /// 全新安装及不含 iconStyle 字段的旧版布局默认使用经典图标（.classic）。
    static func read(from url: URL) throws -> IconStyle {
        if !FileManager.default.fileExists(atPath: url.path) { return .classic }
        struct Preference: Decodable { let iconStyle: IconStyle? }
        return try JSONDecoder().decode(Preference.self, from: Data(contentsOf: url)).iconStyle ?? .classic
    }
}

extension IconStyle: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "original", "brand":
            // 旧版内置图标已下线，迁移到当前默认的经典图标。
            self = .classic
        default:
            guard let style = IconStyle(rawValue: raw) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "未知的应用图标样式：\(raw)")
            }
            self = style
        }
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
