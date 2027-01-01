// Store 偏好与系统集成扩展：管理外观实时预览/提交，以及快捷键、F4 启动台键、图标样式和触控板手势切换。
// 系统级服务开关均遵循“先切换服务 -> 持久化 -> 异常回滚服务”的一致性边界；非致命权限状态仅记录为设置页常驻提示。

import AppKit

extension Store {
    var iconSize: Double { appearanceValue(.iconSize) }
    var dimming: Double { appearanceValue(.dimming) }

    /// 读取外观字段的生效值，优先返回滑块拖动中的临时预览值。
    func appearanceValue(_ field: AppearanceField) -> Double {
        appearancePreviews[field] ?? layout[keyPath: field.keyPath]
    }

    /// 校验并记录外观临时预览值，不立即写盘以保证拖动流畅。
    func previewAppearance(_ field: AppearanceField, value: Double) throws {
        guard value.isFinite, field.range.contains(value) else { throw LayoutError.invalid("外观设置数值无效") }
        if appearanceValue(field) != value { appearancePreviews[field] = value }
    }

    /// 将累积的外观预览值一次性持久化到布局并清空预览表。
    @discardableResult func commitAppearancePreviews() -> Bool {
        guard !appearancePreviews.isEmpty else { return true }
        var candidate = layout
        for (field, value) in appearancePreviews { candidate[keyPath: field.keyPath] = value }
        do {
            if candidate != layout { try persist(candidate); layout = candidate }
            appearancePreviews = [:]
            return true
        } catch { self.error = "保存外观失败：\(error.localizedDescription)"; return false }
    }

    func cancelAppearancePreviews() {
        if !appearancePreviews.isEmpty { appearancePreviews = [:] }
    }

    func iconPreview(_ style: IconStyle, appearance: IconAppearance) throws -> NSImage {
        let name = style.assetName(for: appearance)
        if let image = iconPreviews[name] { return image }
        let image = try LauncherIcon.image(style, appearance: appearance)
        iconPreviews[name] = image
        return image
    }

    func prepareIconPreviews() throws {
        for style in IconStyle.allCases {
            for appearance in IconAppearance.allCases { _ = try iconPreview(style, appearance: appearance) }
        }
    }

    /// 开始录制全局快捷键：先临时注销现有热键，避免录制按键时触发启动台切换。
    func beginShortcutRecording() throws {
        guard let onShortcutChange else { throw LayoutError.invalid("全局快捷键服务尚未就绪") }
        try onShortcutChange(nil)
        recordingShortcut = true
    }

    /// 按当前 F4（启动台键）选择同步系统按键拦截；权限缺失或监听失败只保留设置内提示，不弹全局错误。
    func reconnectSystemLaunchKey() {
        let enabled = layout.shortcut == "f4"
        do {
            try onSystemLaunchKeyChange?(enabled)
            systemLaunchKeyIssue = nil
        } catch {
            systemLaunchKeyRunning = false
            systemLaunchKeyIssue = error.localizedDescription
        }
    }

    /// 重新连接当前触控板捏合模式；失败仅更新常驻警告文案，不弹全局错误。
    func reconnectPinchGesture() {
        do {
            try onPinchModeChange?(layout.pinchMode)
            if layout.pinchMode == .off || pinchRunning { pinchIssue = nil }
        } catch {
            pinchRunning = false
            pinchIssue = error.localizedDescription
        }
    }

    /// 切换应用图标样式：落盘失败则回滚图标，成功后再通知外部刷新回调。
    func updateIconStyle(_ style: IconStyle) throws {
        guard let onIconStyleChange else { throw LayoutError.invalid("应用图标服务尚未就绪") }
        let previous = layout.iconStyle
        var candidate = layout; candidate.iconStyle = style
        do {
            try onIconStyleChange(style)
            try persist(candidate)
            layout = candidate
        } catch {
            let failure = error
            do { try onIconStyleChange(previous) }
            catch { throw LayoutError.invalid("\(failure.localizedDescription)；恢复原应用图标也失败：\(error.localizedDescription)") }
            throw failure
        }
        onIconStyleSaved?()
    }

    /// 切换触控板捏合手势模式：持久化失败时自动回滚手势监听状态。
    func updatePinchMode(_ mode: PinchMode) throws {
        guard let onPinchModeChange else { throw LayoutError.invalid("触控板手势服务尚未就绪") }
        var candidate = layout; candidate.pinchMode = mode
        let previous = layout.pinchMode
        do {
            try onPinchModeChange(mode)
            try persist(candidate)
            layout = candidate
            pinchIssue = nil
        } catch {
            let failure = error
            do { try onPinchModeChange(previous) }
            catch { throw LayoutError.invalid("\(failure.localizedDescription)；恢复原触控板手势状态也失败：\(error.localizedDescription)") }
            pinchIssue = layout.pinchMode == .off || pinchRunning ? nil : failure.localizedDescription
            throw failure
        }
    }

    func endShortcutRecording() throws {
        recordingShortcut = false
        guard let onShortcutChange else { throw LayoutError.invalid("全局快捷键服务尚未就绪") }
        try onShortcutChange(layout.resolvedShortcut)
    }

    /// 更新全局快捷键配置：校验通过后切换监听并落盘，任一步失败均回滚旧热键。
    func updateShortcut(_ mode: String, custom: KeyShortcut? = nil, clearCustom: Bool = false) throws {
        guard let onShortcutChange else { throw LayoutError.invalid("全局快捷键服务尚未就绪") }
        var candidate = layout; candidate.shortcut = mode
        if clearCustom { candidate.customShortcut = nil } else if let custom { candidate.customShortcut = custom }
        _ = try candidate.validated()
        let previous = layout.resolvedShortcut
        do {
            try onShortcutChange(candidate.resolvedShortcut)
            try persist(candidate)
            layout = candidate
        } catch {
            let failure = error
            do { try onShortcutChange(previous) }
            catch { throw LayoutError.invalid("\(failure.localizedDescription)；恢复原快捷键也失败：\(error.localizedDescription)") }
            throw failure
        }
        reconnectSystemLaunchKey()
    }
}
