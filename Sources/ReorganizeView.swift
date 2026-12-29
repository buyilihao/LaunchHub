// 布局整理弹窗视图（SwiftUI）：固定按名称排序并默认系统应用在前，收集分组策略与页面范围并提交给 Store.reorganize。

import SwiftUI

/// 一键整理配置面板，基于打开弹窗时冻结的 displayed 列表与 currentPage 执行整理。
struct ReorganizeView: View {
    @ObservedObject var store: Store
    let displayed: [String]
    let currentPage: Int
    @State private var options: ArrangeOptions = {
        var options = ArrangeOptions()
        options.sort = .name
        options.apple = .first
        return options
    }()
    @State private var scope = "current"
    @State private var selected: Set<Int> = []
    @State private var message: String?
    var pageCount: Int { max(1, store.layout.displayPages(displayed, preserve: store.layout.sort == "custom").count) }
    var body: some View {
        VStack(spacing: 16) {
            Text("整理布局").font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading)
            Form {
                if !options.ungroup { Toggle("同时排序文件夹内应用", isOn: $options.sortFolderContents) }
                Picker("系统应用位置", selection: $options.apple) { Text("与其他应用混排").tag(Placement.mixed); Text("其他应用前").tag(Placement.first); Text("其他应用后").tag(Placement.last) }
                Toggle("解散所有分组", isOn: $options.ungroup)
                if !options.ungroup { Picker("文件夹位置", selection: $options.folders) { Text("与应用混排").tag(Placement.mixed); Text("应用之前").tag(Placement.first); Text("应用之后").tag(Placement.last) } }
                Picker("应用到", selection: $scope) { Text("当前页面（\(currentPage + 1)）").tag("current"); Text("全部页面").tag("all"); Text("所选页面").tag("selected") }
                if scope == "selected" {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
                        ForEach(0..<pageCount, id: \.self) { page in
                            Toggle("第 \(page + 1) 页", isOn: Binding(get: { selected.contains(page) }, set: { if $0 { selected.insert(page) } else { selected.remove(page) } }))
                        }
                    }
                }
                if scope != "current" { Toggle("跨页面整理", isOn: $options.acrossPages) }
            }.formStyle(.grouped)
            if let message { Text(message).foregroundStyle(.red).font(.callout).frame(maxWidth: .infinity, alignment: .leading) }
            HStack {
                Button("导出布局备份…") { store.exportBackup() }
                Spacer()
                Button("取消") { store.reorganizing = false }.keyboardShortcut(.cancelAction)
                Button("重新整理") { apply() }.keyboardShortcut(.defaultAction).disabled(displayed.isEmpty || (scope == "selected" && selected.isEmpty))
            }
        }.padding(24).frame(width: 590, height: scope == "selected" ? 650 : 550)
    }
    func apply() {
        var request = options
        request.pages = scope == "all" ? Set(0..<pageCount) : scope == "current" ? [currentPage] : selected
        if scope == "current" { request.acrossPages = false }
        do { try store.reorganize(request, displayed: displayed); store.reorganizing = false }
        catch { message = error.localizedDescription }
    }
}
