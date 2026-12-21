// 布局一键整理算法与图标主色排序计算：纯模型变换，不依赖 UI 或文件系统状态。

import Foundation

/// 整理排序维度。
enum ArrangeSort: String, CaseIterable, Identifiable {
    case current, name, added, used, color
    var id: String { rawValue }
    var title: String { switch self { case .current: return "当前顺序"; case .name: return "名称"; case .added: return "添加日期"; case .used: return "上次使用"; case .color: return "图标颜色" } }
}
enum Placement: String, CaseIterable, Identifiable {
    case mixed, first, last
    var id: String { rawValue }
}
/// 整理请求选项，描述排序方式、特殊置顶/置底规则、分组策略与目标页码集合。
struct ArrangeOptions {
    var sort: ArrangeSort = .current
    var descending = false
    var apple: Placement = .mixed
    var folders: Placement = .mixed
    var ungroup = false
    var sortFolderContents = true
    var acrossPages = false
    var pages: Set<Int> = []
}
/// 单项参与整理所需的元数据快照，由调用方按需注入以避免重复计算。
struct ArrangeMetadata {
    var name: String
    var isApple: Bool?
    var added: Date?
    var used: Date?
    var color: Double?
}
extension Layout {
    func reorganized(options: ArrangeOptions, displayed: [String], metadata: [String: ArrangeMetadata]) throws -> Layout {
        try reorganized(options: options, displayed: displayed, metadataFor: { _ in metadata })
    }
    /// 按选项重排指定页面中的可见项（支持解散分组、排序文件夹内容与跨页重排），并保留隐藏/离线项占位。
    func reorganized(options: ArrangeOptions, displayed: [String],
                     metadataFor: (Set<String>) throws -> [String: ArrangeMetadata]) throws -> Layout {
        _ = try validated()
        var pages = displayPages(displayed, preserve: sort == "custom")
        let count = max(1, pages.count)
        let orderIDs = Set(order)
        guard !options.pages.isEmpty, options.pages.allSatisfy({ (0..<count).contains($0) }), Set(displayed).count == displayed.count,
              displayed.allSatisfy({ orderIDs.contains($0) && !hidden.contains($0) }) else { throw LayoutError.invalid("请选择有效的页面范围") }
        var result = self
        let folderMap = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        if pages.isEmpty { return self }
        let selectedItems = Set(options.pages.flatMap { pages[$0] })
        let selectedFolderIDs = selectedItems.filter { folderMap[$0] != nil }
        var requiredItems = options.ungroup ? selectedItems.subtracting(selectedFolderIDs) : selectedItems
        if options.ungroup || (options.sortFolderContents && options.sort != .current) {
            for id in selectedFolderIDs {
                requiredItems.formUnion(folderMap[id]!.apps.filter { !hidden.contains($0) })
            }
        }
        let metadata = try metadataFor(requiredItems)
        var parkedChildren: [String] = []
        if options.ungroup {
            for page in options.pages.sorted() {
                let children = pages[page].compactMap { folderMap[$0] }.flatMap(\.apps)
                pages[page].removeAll { folderMap[$0] != nil }
                pages[page] += children.filter { metadata[$0] != nil && !hidden.contains($0) }
                parkedChildren += children.filter { metadata[$0] == nil || hidden.contains($0) }
            }
            result.folders.removeAll { selectedFolderIDs.contains($0.id) }
        }
        let retainedFolderIDs = Set(result.folders.map(\.id))
        func sorted(_ items: [String], folderContents: Bool = false) throws -> [String] {
            for id in items {
                guard metadata[id] != nil else { throw LayoutError.invalid("整理所需的应用信息缺失：\(id)") }
                if options.sort == .color, metadata[id]?.color == nil { throw LayoutError.invalid("无法读取图标颜色：\(metadata[id]!.name)") }
                if options.apple != .mixed, metadata[id]?.isApple == nil { throw LayoutError.invalid("无法读取应用归属：\(metadata[id]!.name)") }
            }
            let positions = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($0.element, $0.offset) })
            func rank(_ flag: Bool, _ placement: Placement) -> Int { placement == .mixed ? 0 : (flag ? (placement == .first ? -1 : 1) : 0) }
            return items.sorted { a, b in
                let left = metadata[a]!, right = metadata[b]!
                if !folderContents {
                    let fa = rank(retainedFolderIDs.contains(a), options.folders), fb = rank(retainedFolderIDs.contains(b), options.folders)
                    if fa != fb { return fa < fb }
                }
                if options.apple != .mixed {
                    let aa = rank(left.isApple!, options.apple), ab = rank(right.isApple!, options.apple)
                    if aa != ab { return aa < ab }
                }
                let comparison: ComparisonResult
                switch options.sort {
                case .current: return positions[a]! < positions[b]!
                case .name: comparison = left.name.localizedStandardCompare(right.name)
                case .color: comparison = left.color! == right.color! ? .orderedSame : (left.color! < right.color! ? .orderedAscending : .orderedDescending)
                case .added, .used:
                    let ad = options.sort == .added ? left.added : left.used
                    let bd = options.sort == .added ? right.added : right.used
                    // 缺失日期信息的条目排在有日期条目之后，并保持原有相对顺序。
                    if ad == nil || bd == nil { if ad == nil && bd == nil { return positions[a]! < positions[b]! }; return ad != nil }
                    comparison = bd!.compare(ad!)
                }
                if comparison == .orderedSame { return positions[a]! < positions[b]! }
                return comparison == (options.descending ? .orderedDescending : .orderedAscending)
            }
        }
        let indexes = options.pages.sorted()
        if options.acrossPages {
            let arranged = try sorted(indexes.flatMap { pages[$0] })
            var offset = 0
            for index in indexes {
                let length = pages[index].count
                pages[index] = Array(arranged[offset..<offset + length]); offset += length
            }
        } else {
            for index in indexes { pages[index] = try sorted(pages[index]) }
        }
        if !options.ungroup, options.sortFolderContents, options.sort != .current {
            for index in result.folders.indices where selectedFolderIDs.contains(result.folders[index].id) {
                let members = result.folders[index].apps
                let visibleMembers = members.filter { metadata[$0] != nil && !hidden.contains($0) }
                let visibleMemberIDs = Set(visibleMembers)
                var sortedMembers = try sorted(visibleMembers, folderContents: true).makeIterator()
                let boundaryIndexes = result.folders[index].pageStarts?.compactMap { members.firstIndex(of: $0) }
                result.folders[index].apps = members.map { visibleMemberIDs.contains($0) ? sortedMembers.next()! : $0 }
                result.folders[index].pageStarts = boundaryIndexes?.map { result.folders[index].apps[$0] }
            }
        }
        // 按原顶层顺序回填重排后的可见项，确保隐藏与离线条目保留在原槽位；解散分组带出的离线/隐藏子项追加到末尾。
        let arranged = pages.flatMap { $0 }
        let displayedSet = Set(displayed)
        var iterator = arranged.makeIterator()
        var newOrder: [String] = []
        for id in order {
            if displayedSet.contains(id) { if let next = iterator.next() { newOrder.append(next) } }
            else { newOrder.append(id) }
        }
        newOrder.append(contentsOf: iterator)
        newOrder.append(contentsOf: parkedChildren)
        result.order = newOrder
        if pageStarts != nil { result.pageStarts = pages.dropFirst().compactMap(\.first).filter { newOrder.first != $0 } }
        result.sort = "custom"; result.descending = false
        return try result.validated()
    }
}

/// 彩色图标按色相自红色起排序，随后排列无彩色图标（从黑到白）。
/// 使用透明度与饱和度加权色相直方图，避免透明留白与灰色边框主导主色判定。
struct IconColorRank {
    static func value(rgba: [UInt8]) throws -> Double {
        guard !rgba.isEmpty, rgba.count % 4 == 0 else { throw LayoutError.invalid("图标像素格式无效") }
        var bins = Array(repeating: 0.0, count: 36)
        var alphaTotal = 0.0, lightTotal = 0.0, chromaTotal = 0.0
        for index in stride(from: 0, to: rgba.count, by: 4) {
            let alpha = Double(rgba[index + 3]) / 255
            guard alpha > 0.05 else { continue }
            let r = Double(rgba[index]) / 255, g = Double(rgba[index + 1]) / 255, b = Double(rgba[index + 2]) / 255
            let maximum = max(r, g, b), minimum = min(r, g, b), delta = maximum - minimum
            alphaTotal += alpha; lightTotal += (maximum + minimum) / 2 * alpha
            guard delta > 0.08, maximum > 0 else { continue }
            var hue: Double
            if maximum == r { hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if maximum == g { hue = (b - r) / delta + 2 }
            else { hue = (r - g) / delta + 4 }
            hue /= 6; if hue < 0 { hue += 1 }
            let weight = delta / maximum * alpha
            bins[min(35, Int(hue * 36))] += weight; chromaTotal += weight
        }
        guard alphaTotal > 0 else { throw LayoutError.invalid("应用图标没有可见像素") }
        if chromaTotal / alphaTotal < 0.04 { return 1 + lightTotal / alphaTotal }
        let index = bins.indices.max { bins[$0] < bins[$1] }!
        return Double(index) / 36
    }
}
