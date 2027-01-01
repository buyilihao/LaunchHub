// 设置弹窗视图及其外观/网格子控件：涵盖外观、行为（登录项/快捷键/F4 权限）、应用来源、备份与关于页签。
// 滑块类外观参数先经 Store 实时预览，在结束拖动或关闭弹窗时统一提交持久化。

import SwiftUI
import ServiceManagement

/// 启动台设置主面板，以分栏表单形式读写 Layout 配置、登录项与辅助功能状态。
struct SettingsView: View {
    @ObservedObject var store: Store
    @Environment(\.colorScheme) private var colorScheme
    @State private var tab = "appearance"
    @State private var login = SMAppService.mainApp.status == .enabled
    private var iconAppearance: IconAppearance { colorScheme == .dark ? .dark : .light }
    func binding<T>(_ key: WritableKeyPath<Layout, T>) -> Binding<T> {
        Binding(get: { store.layout[keyPath: key] }, set: { value in store.change { $0[keyPath: key] = value } })
    }
    var body: some View {
        VStack(spacing: 20) {
            HStack { Text("设置").font(.title2.bold()); Spacer(); Button("完成") { if store.commitAppearancePreviews() { store.settings = false } }.keyboardShortcut(.defaultAction) }
            Picker("", selection: $tab) { Text("外观").tag("appearance"); Text("行为").tag("behavior"); Text("应用").tag("apps"); Text("备份").tag("backup"); Text("关于").tag("about") }.pickerStyle(.segmented)
            if tab == "about" {
                AboutView()
            } else {
                ScrollView {
                    Form {
                        if tab == "appearance" {
                            Toggle("隐藏程序坞", isOn: binding(\.hideDock))
                            Picker("浏览样式", selection: binding(\.scrolling)) { Text("分页").tag(false); Text("滚动").tag(true) }
                            GridCountStepper(title: "每行数量", unit: "个", value: binding(\.columns), range: 3...12)
                            GridCountStepper(title: "每页行数", unit: "行", value: binding(\.rows), range: 2...8)
                            GridLayoutPresets(columns: store.layout.columns, rows: store.layout.rows) { columns, rows in
                                guard store.layout.columns != columns || store.layout.rows != rows else { return }
                                store.change {
                                    $0.columns = columns
                                    $0.rows = rows
                                }
                            }
                            LabeledContent("图标大小") { AppearanceSlider(store: store, field: .iconSize) }
                            LabeledContent("背景", value: "系统壁纸")
                            LabeledContent("背景深度") { AppearanceSlider(store: store, field: .dimming) }
                            Toggle("隐藏应用名称", isOn: binding(\.hideNames))
                            Toggle("显示菜单栏图标", isOn: binding(\.showMenuBarIcon))
                            Toggle("显示程序坞图标", isOn: binding(\.showDockIcon))
                            LabeledContent("应用图标") {
                                HStack(spacing: 8) {
                                    ForEach(IconStyle.allCases) { style in
                                        if let image = store.iconPreviews[style.assetName(for: iconAppearance)] {
                                            Button {
                                                do { try store.updateIconStyle(style) } catch { store.error = error.localizedDescription }
                                            } label: {
                                                Image(nsImage: image).resizable().frame(width: 44, height: 44)
                                                    .padding(3).background(store.layout.iconStyle == style ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 12))
                                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(store.layout.iconStyle == style ? Color.accentColor : .clear, lineWidth: 2))
                                            }.buttonStyle(.plain).help(style.title)
                                                .accessibilityLabel("应用图标：\(style.title)")
                                                .accessibilityValue(store.layout.iconStyle == style ? "已选择" : "")
                                        }
                                    }
                                }
                            }
                        } else if tab == "behavior" {
                            Toggle("开机自启动", isOn: $login).onChange(of: login) { _, value in
                                do { if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                                catch { store.error = "修改登录项失败：\(error.localizedDescription)"; login = SMAppService.mainApp.status == .enabled }
                            }
                            Picker("全局快捷键", selection: Binding(get: { store.layout.shortcut }, set: { mode in
                                do { try store.updateShortcut(mode) } catch { store.error = error.localizedDescription }
                            })) {
                                Text("⌥ 空格").tag("optionSpace"); Text("⌃ 空格").tag("controlSpace"); Text("F4").tag("f4"); Text("关闭").tag("off")
                                if let shortcut = store.layout.customShortcut { Text(shortcut.display).tag("custom") }
                            }.disabled(store.recordingShortcut)
                            ShortcutRecorder(store: store)
                            Toggle("系统 F4 键", isOn: Binding(get: { store.layout.systemLaunchKey }, set: { enabled in
                                do { try store.updateSystemLaunchKey(enabled) } catch { store.error = error.localizedDescription }
                            }))
                            if !AXIsProcessTrusted() {
                                Text("接管键盘上的启动台键需要辅助功能权限。").font(.callout).foregroundStyle(.secondary)
                                Button("请求辅助功能权限…") {
                                    store.settings = false; store.dismiss?()
                                    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                                    _ = AXIsProcessTrustedWithOptions(options)
                                }
                            } else if store.layout.systemLaunchKey && !store.systemLaunchKeyRunning {
                                Button("重新连接系统 F4 键") {
                                    do { try store.updateSystemLaunchKey(true) } catch { store.error = error.localizedDescription }
                                }
                            }
                            Picker("触控板捏合", selection: Binding(get: { store.layout.pinchMode }, set: { mode in
                                do { try store.updatePinchMode(mode) } catch { store.error = error.localizedDescription }
                            })) {
                                ForEach(PinchMode.allCases) { Text($0.title).tag($0) }
                            }
                            if store.layout.pinchMode != .off && !store.pinchRunning {
                                Text("捏合手势未在监听：请在系统设置 → 隐私与安全性中允许 LaunchHub 使用“辅助功能”或“输入监控”，然后重新连接。").font(.callout).foregroundStyle(.secondary)
                                Button("重新连接触控板手势") {
                                    do { try store.updatePinchMode(store.layout.pinchMode) } catch { store.error = error.localizedDescription }
                                }
                            } else {
                                Text("内捏打开启动台，外张收起启动台。").font(.callout).foregroundStyle(.secondary)
                            }
                            Picker("触发角", selection: binding(\.hotCorner)) { Text("关闭").tag("off"); Text("左上角").tag("tl"); Text("右上角").tag("tr"); Text("左下角").tag("bl"); Text("右下角").tag("br") }
                            Picker("显示屏幕", selection: binding(\.screen)) {
                                ForEach(ScreenTarget.allCases) { Text($0.title).tag($0.rawValue) }
                            }
                            Picker("回到主页面", selection: binding(\.pageReturnPolicy)) {
                                ForEach(PageReturnPolicy.allCases) { Text($0.title).tag($0) }
                            }
                            Toggle("搜索包含隐藏应用", isOn: binding(\.showHiddenInSearch))
                            Toggle("按住 Option 进入卸载模式", isOn: binding(\.optionUninstall))
                            Text("⌘ 单击多选；拖拽调整顺序或归组。方向键选择应用，Return 打开，Esc 返回。").font(.callout).foregroundStyle(.secondary)
                        } else if tab == "apps" {
                            Section("应用来源") {
                                ForEach(SourceSelection.defaultRoots, id: \.self) { path in
                                    Text(displayPath(path))
                                }
                                ForEach(store.layout.sources, id: \.self) { path in
                                    HStack {
                                        Toggle(isOn: Binding(get: { !store.layout.disabledSources.contains(path) }, set: { store.setSourceEnabled(path, enabled: $0) })) {
                                            Text(path).lineLimit(1).help(path)
                                        }.toggleStyle(.switch).accessibilityLabel("启用来源：\(path)")
                                        Button("移除") { store.removeSource(path) }.accessibilityLabel("移除来源：\(path)")
                                    }
                                }
                                Button("添加文件夹…") { store.addSource() }
                            }
                            Section("隐藏的应用") {
                                if store.layout.hidden.isEmpty { Text("没有隐藏的应用").foregroundStyle(.secondary) }
                                ForEach(Array(store.layout.hidden).sorted(), id: \.self) { id in HStack { Text(store.name(id)); Spacer(); Button("取消隐藏") { store.unhideApplication(id) } } }
                            }
                        } else if tab == "backup" {
                            Button("导出备份…") { store.exportBackup() }
                            Button("导入备份…") { store.importBackup() }
                            Button("导入旧版启动台布局…") { store.importLegacyLaunchpad() }
                            Text("保留应用排序、文件夹和设置。导入时自动跳过本机未安装的应用，并备份当前布局。旧版启动台导入会优先读取系统残留数据库，不可用时再手动选择数据库文件。").font(.callout).foregroundStyle(.secondary)
                            LabeledContent("已发现应用", value: "\(store.apps.count)")
                        }
                    }.formStyle(.grouped)
                }
            }
        }.padding(24).frame(width: 570, height: 570)
            .onAppear {
                do { try store.prepareIconPreviews() }
                catch { store.error = error.localizedDescription }
            }
            .onDisappear { store.commitAppearancePreviews() }
            .alert("操作失败", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                Button("好") { store.error = nil }
            } message: { Text(store.error ?? "") }
    }
    private func displayPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

/// 外观实时预览滑块：拖动中仅更新预览值，松手或无拖拽会话的步进调整后立即提交。
struct AppearanceSlider: View {
    @ObservedObject var store: Store
    let field: AppearanceField
    @State private var editing = false

    var body: some View {
        Slider(value: Binding(get: { store.appearanceValue(field) }, set: { value in
            do {
                try store.previewAppearance(field, value: value)
                // 键盘与无障碍步进调整可能没有拖拽编辑会话，需立即提交预览。
                if !editing { store.commitAppearancePreviews() }
            } catch { store.error = error.localizedDescription }
        }), in: field.range, onEditingChanged: { active in
            editing = active
            if !active { store.commitAppearancePreviews() }
        })
        .onDisappear { if store.settings { store.commitAppearancePreviews() } }
    }
}

/// 带范围禁用态与等宽数字展示的网格行列数步进控件。
struct GridCountStepper: View {
    let title: String
    let unit: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                Button {
                    guard value > range.lowerBound else { return }
                    value -= 1
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 26)
                }
                .buttonStyle(GridStepperButtonStyle())
                .disabled(value <= range.lowerBound)
                .help("减少\(title)（最小 \(range.lowerBound)）")
                .accessibilityLabel("减少\(title)")

                Text("\(value) \(unit)")
                    .font(.body.monospacedDigit().weight(.medium))
                    .frame(minWidth: 50)
                    .multilineTextAlignment(.center)
                    .accessibilityLabel("\(title)：\(value) \(unit)")

                Button {
                    guard value < range.upperBound else { return }
                    value += 1
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 26)
                }
                .buttonStyle(GridStepperButtonStyle())
                .disabled(value >= range.upperBound)
                .help("增加\(title)（最大 \(range.upperBound)）")
                .accessibilityLabel("增加\(title)")
            }
            .padding(2)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }
}

/// 常用行列组合（宽松 / 默认 / 紧凑）快捷切换按钮组。
struct GridLayoutPresets: View {
    private struct Preset: Identifiable {
        let label: String
        let columns: Int
        let rows: Int
        var id: String { "\(columns)x\(rows)" }
        var title: String { "\(label) \(columns)×\(rows)" }
    }

    private static let presets = [
        Preset(label: "宽松", columns: 5, rows: 4),
        Preset(label: "默认", columns: 7, rows: 5),
        Preset(label: "紧凑", columns: 9, rows: 6)
    ]

    let columns: Int
    let rows: Int
    let select: (Int, Int) -> Void

    var body: some View {
        LabeledContent("网格预设") {
            HStack(spacing: 6) {
                ForEach(Self.presets) { preset in
                    let selected = columns == preset.columns && rows == preset.rows
                    Button(preset.title) {
                        select(preset.columns, preset.rows)
                    }
                    .buttonStyle(GridPresetButtonStyle(selected: selected))
                    .help("设为每行 \(preset.columns) 个、每页 \(preset.rows) 行")
                    .accessibilityLabel("网格预设：\(preset.title)")
                    .accessibilityValue(selected ? "已选择" : "")
                }
            }
        }
    }
}

private struct GridStepperButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        GridStepperButtonBody(configuration: configuration)
    }
}

private struct GridStepperButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .foregroundStyle(isEnabled ? .primary : .tertiary)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(!isEnabled ? 0.03 : configuration.isPressed ? 0.22 : hovered ? 0.14 : 0.08))
            )
            .scaleEffect(reduceMotion || !isEnabled || !configuration.isPressed ? 1 : 0.94)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .onHover { hovered = isEnabled && $0 }
            .onChange(of: isEnabled) { _, enabled in if !enabled { hovered = false } }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct GridPresetButtonStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        GridPresetButtonBody(configuration: configuration, selected: selected)
    }
}

private struct GridPresetButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let selected: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .font(.callout.monospacedDigit().weight(selected ? .medium : .regular))
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected
                        ? Color.accentColor.opacity(configuration.isPressed ? 0.30 : 0.22)
                        : Color.primary.opacity(configuration.isPressed ? 0.18 : hovered ? 0.12 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.primary.opacity(hovered ? 0.22 : 0.12), lineWidth: selected ? 1.5 : 1)
            )
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1 : 0.97)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
