// 搜索基础排序缓存：在应用排序元数据未变更时复用按当前 Locale 排好的全局顺序。

import Foundation

/// 搜索查询仅在此顺序上做过滤。拥有者在应用排序数据变化时使其失效；
/// 仅改变搜索词或可见性时可直接复用缓存。
struct SearchOrderCache {
    private var ids: [String]?
    private var locale: Locale?
    private(set) var buildCount = 0

    mutating func invalidate() { ids = nil }
    mutating func ordered(_ source: @autoclosure () -> [String], locale: Locale,
                          by comparator: (String, String) -> Bool) -> [String] {
        if let ids, self.locale == locale { return ids }
        let result = source().sorted(by: comparator)
        ids = result
        self.locale = locale
        buildCount += 1
        return result
    }
}
