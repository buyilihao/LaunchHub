// 应用卸载确认弹窗（SwiftUI）与会话状态机：编排后台扫描、运行态检查、模态确认及移入废纸篓流程。

import SwiftUI
import AppKit

struct UninstallRequest: Identifiable { let id: String }
/// 单次卸载会话状态机（@MainActor），协调后台文件扫描、NSAlert 确认与 Dock 图标联动清理。
@MainActor final class UninstallSession: ObservableObject {
    @Published var result: UninstallScan?
    @Published var selected: Set<String> = []
    @Published var scanning = true
    @Published var removing = false
    @Published private(set) var confirming = false
    @Published var message: String?
    private var work: Task<UninstallScan, Error>?
    func start(_ path: String) {
        guard work == nil else { return }
        let job = Task.detached(priority: .userInitiated) { try UninstallScanner(locations: UninstallLocations()).scan(URL(fileURLWithPath: path)) }
        work = job
        Task { [weak self] in
            do {
                let result = try await job.value
                guard !job.isCancelled else { return }
                self?.result = result; self?.selected = Set(result.items.filter(\.selectedByDefault).map(\.id)); self?.scanning = false
            } catch is CancellationError { self?.scanning = false }
            catch { self?.message = error.localizedDescription; self?.scanning = false }
        }
    }
    func stop() { work?.cancel() }
    func remove(store: Store) {
        guard let result, !scanning, !removing, !confirming, !selected.isEmpty else { return }
        if !result.aliasOnly, NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL?.standardizedFileURL == result.application }) {
            message = "应用仍在运行，请先退出应用，再移到废纸篓。"; return
        }
        let host: NSWindow
        do { host = try store.dialogHost() }
        catch { message = "无法显示卸载确认：\(error.localizedDescription)"; return }
        let selection = selected
        let alert = NSAlert(); alert.messageText = "将选中的 \(selection.count) 项移到废纸篓？"
        alert.informativeText = "所选应用及数据可从废纸篓恢复。"
        if selection.contains(result.application.path) { alert.informativeText += "应用成功移除后，也会移除其程序坞图标。" }
        alert.addButton(withTitle: "移到废纸篓"); alert.addButton(withTitle: "取消")
        confirming = true; message = nil
        alert.beginSheetModal(for: host) { [self] response in
            confirming = false
            guard response == .alertFirstButtonReturn else { return }
            removeConfirmed(result, selection: selection, store: store)
        }
    }
    /// 在用户确认后执行卸载：先复查进程状态并预捕获 Dock 记录，再后台移入废纸篓并同步更新 Store。
    private func removeConfirmed(_ result: UninstallScan, selection: Set<String>, store: Store) {
        // 确认弹窗为异步流程，期间目标应用可能被重新打开；执行前再次保持运行态限制。
        if !result.aliasOnly, NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL?.standardizedFileURL == result.application }) {
            message = "应用仍在运行，请先退出应用，再移到废纸篓。"; return
        }
        let dockRemoval: DockIntegration.Removal?
        do {
            dockRemoval = try selection.contains(result.application.path)
                ? DockIntegration.prepareRemoval(result.application, aliasOnly: result.aliasOnly) : nil
        } catch { message = "无法准备移除程序坞图标，尚未开始卸载：\(error.localizedDescription)"; return }
        removing = true; message = nil
        Task {
            do {
                var outcome = try await Task.detached(priority: .userInitiated) { try UninstallExecutor.moveToTrash(selection, scan: result) }.value
                if let dockRemoval {
                    UninstallExecutor.finishDockCleanup(&outcome, application: result.application) { trash in
                        try DockIntegration.remove(dockRemoval, trash: trash,
                            backupURL: store.stateURL.deletingLastPathComponent().appendingPathComponent("dock.before-uninstall.plist"))
                    }
                }
                let moved = Set(outcome.moved.map { $0.original.path })
                if moved.contains(result.application.path) { store.removedApplication(result.application.path) }
                self.result?.items.removeAll { item in moved.contains(item.id) || moved.contains { item.id.hasPrefix($0 + "/") } }
                selected = selected.filter { id in self.result?.items.contains { $0.id == id } == true }
                removing = false
                if outcome.failures.isEmpty { store.uninstallRequest = nil }
                else { message = "已移到废纸篓 \(outcome.moved.count) 项，失败 \(outcome.failures.count) 项：\n" + outcome.failures.joined(separator: "\n") }
            } catch { removing = false; message = error.localizedDescription }
        }
    }
}
/// 卸载详情弹窗：按分类折叠展示关联文件与体积汇总，支持分项勾选和在访达中定位。
struct UninstallView: View {
    @ObservedObject var store: Store
    let path: String
    @StateObject private var session = UninstallSession()
    @State private var expanded = Set(UninstallCategory.allCases)
    var items: [UninstallItem] { session.result?.items ?? [] }
    var selectedBytes: Int64 { items.filter { session.selected.contains($0.id) }.compactMap(\.bytes).reduce(0, +) }
    var unknownSelectedSize: Bool { items.contains { session.selected.contains($0.id) && $0.bytes == nil } }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.name(path)).font(.title2.bold())
                    if !session.scanning { Text("已选 \(session.selected.count) 项 · \(ByteCountFormatter.string(fromByteCount: selectedBytes, countStyle: .file))\(unknownSelectedSize ? " + 未能统计的项目" : "")").foregroundStyle(.secondary) }
                }
                Spacer()
            }
            if session.scanning { Spacer(); HStack { Spacer(); ProgressView("正在扫描关联文件…"); Spacer() }; Spacer() }
            else {
                if session.result?.aliasOnly == true { Text("仅移除别名文件，保留原应用及其数据。").foregroundStyle(.secondary) }
                if let message = session.message { Text(message).foregroundStyle(.red).textSelection(.enabled) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let issues = session.result?.issues, !issues.isEmpty {
                            DisclosureGroup("扫描未完成的路径（\(issues.count)）") {
                                ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in Text(issue).font(.caption).foregroundStyle(.orange).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                            }
                        }
                        ForEach(UninstallCategory.allCases) { category in
                            let group = items.filter { $0.category == category }
                            if !group.isEmpty {
                                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(category) }, set: { if $0 { expanded.insert(category) } else { expanded.remove(category) } })) {
                                    ForEach(group) { item in row(item) }
                                } label: {
                                    Toggle(category.rawValue, isOn: Binding(get: { group.allSatisfy { session.selected.contains($0.id) } }, set: { value in
                                        if value { session.selected.formUnion(group.map(\.id)) } else { session.selected.subtract(group.map(\.id)) }
                                    })).font(.headline)
                                }
                            }
                        }
                    }.padding(2)
                }
            }
            Divider()
            HStack {
                Toggle("全部", isOn: Binding(get: { !items.isEmpty && session.selected.count == items.count }, set: { session.selected = $0 ? Set(items.map(\.id)) : [] })).disabled(session.scanning || session.removing || items.isEmpty)
                Spacer()
                Button("取消") { session.stop(); store.uninstallRequest = nil }.disabled(session.removing).keyboardShortcut(.cancelAction)
                Button(session.removing ? "正在移到废纸篓…" : "移到废纸篓", role: .destructive) { session.remove(store: store) }.disabled(session.scanning || session.removing || session.selected.isEmpty)
            }
        }.padding(24).frame(width: 690, height: 610)
            .disabled(session.confirming)
            .task { session.start(path) }.onDisappear { session.stop() }
    }
    func row(_ item: UninstallItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle(isOn: Binding(get: { session.selected.contains(item.id) }, set: { if $0 { session.selected.insert(item.id) } else { session.selected.remove(item.id) } })) { EmptyView() }.labelsHidden().accessibilityLabel(item.url.lastPathComponent)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.url.lastPathComponent).lineLimit(1)
                Text((item.url.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                if let note = item.note { Text(note).font(.caption).foregroundStyle(.orange) }
            }
            Spacer()
            Text(item.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "未能统计").font(.caption).foregroundStyle(.secondary)
            Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]); NSApp.hide(nil) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).help("在访达中显示")
        }.padding(.vertical, 6).padding(.leading, 6).disabled(session.removing)
    }
}
