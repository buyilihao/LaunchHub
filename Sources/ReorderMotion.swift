// 网格拖拽重排的投影偏移计算与松手落位飞行动画：基于网格锚点推算重排前后各页图标位置。

import SwiftUI

/// 重排预览让位与松手落位共用的弹簧动画配置。
enum ReorderAppearance {
    static let animation = Animation.spring(response: 0.30, dampingFraction: 0.88)
}

/// 以当前页首个已知锚点图标反推网格原点与步距，计算重排前后所有项目的目标坐标及视觉位移偏移量。
struct ReorderProjection {
    let offsets: [String: CGSize]
    let destinations: [String: CGRect]

    init?(before: [[String]], after: [[String]], page: Int, columns: Int,
          cells: [String: CGRect], tiles: [String: TileHitArea], pageWidth: CGFloat) {
        guard before.indices.contains(page),
              let anchor = before[page].enumerated().first(where: { cells[$0.element] != nil && tiles[$0.element]?.regions.first != nil }),
              let cell = cells[anchor.element], let icon = tiles[anchor.element]?.regions.first else { return nil }
        // 水平步距中的 12 pt 间距与 PageGridLayout.spacing 保持一致。
        let pitch = CGSize(width: cell.width + 12, height: cell.height)
        let origin = CGPoint(x: icon.minX - CGFloat(anchor.offset % columns) * pitch.width,
                             y: icon.minY - CGFloat(anchor.offset / columns) * pitch.height)
        func frames(_ pages: [[String]]) -> [String: CGRect] {
            var result: [String: CGRect] = [:]
            for (p, ids) in pages.enumerated() {
                for (index, id) in ids.enumerated() {
                    result[id] = CGRect(x: origin.x + CGFloat(p - page) * pageWidth + CGFloat(index % columns) * pitch.width,
                                        y: origin.y + CGFloat(index / columns) * pitch.height, width: icon.width, height: icon.height)
                }
            }
            return result
        }
        let starts = frames(before)
        let ends = frames(after)
        destinations = ends
        offsets = starts.reduce(into: [:]) { result, item in
            if let end = ends[item.key] {
                result[item.key] = CGSize(width: end.minX - item.value.minX, height: end.minY - item.value.minY)
            }
        }
    }
}

/// 拖拽重排松手后的瞬时飞行状态，承载从释放位置飞向目标槽位的图标精灵。
struct ReorderDropFlight: Identifiable {
    struct Sprite: Identifiable {
        let id: String
        let image: NSImage
        let start: CGRect
        let end: CGRect
    }
    let id = UUID()
    let sprites: [Sprite]
    let moving: Set<String>
    let pages: [[String]]
    let page: Int
    let revision: UInt64
}

/// 渲染重排落位飞行覆盖层；不拦截命中测试，动画结束后交回静态网格显示。
struct ReorderDropFlightView: View {
    let flight: ReorderDropFlight
    let completed: () -> Void
    @State private var arrived = false
    var body: some View {
        ZStack {
            ForEach(flight.sprites) { sprite in
                Image(nsImage: sprite.image).resizable().interpolation(.high).scaledToFit()
                    .frame(width: sprite.start.width, height: sprite.start.height)
                    .scaleEffect(arrived ? sprite.end.width / sprite.start.width : 1)
                    .position(x: arrived ? sprite.end.midX : sprite.start.midX,
                              y: arrived ? sprite.end.midY : sprite.start.midY)
            }
        }.allowsHitTesting(false)
            .onAppear {
                withAnimation(ReorderAppearance.animation, completionCriteria: .removed) { arrived = true } completion: { completed() }
            }
    }
}
