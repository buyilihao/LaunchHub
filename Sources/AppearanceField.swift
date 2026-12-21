// 连续可调外观属性定义（图标尺寸、背景暗化），供设置面板滑块实时预览与取值边界约束使用。
import Foundation

/// 连续外观控制项可与已保存布局分离地实时预览，统一映射对应的 Layout KeyPath 与合法范围。
enum AppearanceField: Hashable {
    case iconSize, dimming

    var keyPath: WritableKeyPath<Layout, Double> {
        switch self {
        case .iconSize: return \.iconSize
        case .dimming: return \.dimming
        }
    }
    var range: ClosedRange<Double> {
        switch self {
        case .iconSize: return 40...140
        case .dimming: return 0...0.8
        }
    }
}
