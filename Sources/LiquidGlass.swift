// 液态玻璃外观封装：macOS 26+ 优先使用系统 Liquid Glass 材质，旧系统回退为渐变高光半透明玻璃。

import SwiftUI

extension View {
    /// 以指定形状为视图叠加液态玻璃材质；`interactive` 在系统支持时启用悬停与按压反馈。
    @ViewBuilder func liquidGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(interactive ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            background {
                shape.fill(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.10)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
            }
            .overlay {
                shape.stroke(LinearGradient(colors: [.white.opacity(0.72), .white.opacity(0.18)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            }
        }
    }
}

/// 文件夹图块的可视区域：与应用图标一致的 80% 居中边界及连续圆角。
struct FolderGlassShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let box = CGRect(x: rect.midX - side * 0.4, y: rect.midY - side * 0.4,
                         width: side * 0.8, height: side * 0.8)
        return Path(roundedRect: box, cornerRadius: side * 0.184, style: .continuous)
    }
}
