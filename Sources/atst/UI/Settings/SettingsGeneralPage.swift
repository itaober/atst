import AppKit
import Carbon
import SwiftUI

private enum ShortcutTarget: Equatable {
    case text
    case screenshot
}

/// Root ("General") settings page: permissions, common options, translator
/// entry rows, hotkeys, screenshot OCR, cache and stats. Owns the hotkey
/// recording and permission-polling state so the shell stays a thin router.
struct SettingsGeneralPage: View {
    @Binding var draft: AppConfiguration
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var cache: TranslationCache
    @ObservedObject var stats: TranslationStats
    var save: () -> Void
    var debouncedSave: () -> Void
    var onInput: (String) -> Void
    var openAIPage: () -> Void
    var openAPIPage: () -> Void
    var openGlossary: () -> Void

    @State private var accessibilityTrusted = PermissionChecker.isAccessibilityTrusted
    @State private var loginItem = LoginItem.state
    @State private var screenRecordingTrusted = PermissionChecker.isScreenRecordingTrusted
    /// `IsSecureEventInputEnabled()` — when another app puts the system
    /// into Secure Keyboard Entry mode, atst can't read the selection even
    /// with every permission granted. Polling this lets the
    /// settings UI surface a warning so the user knows where to look.
    @State private var secureInputActive = IsSecureEventInputEnabled()
    @State private var recordingTarget: ShortcutTarget?
    @State private var shortcutMonitor: Any?
    @State private var shortcutError: String?
    @State private var permissionPollTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                permissionsSection
                translatorNavSection
                generalSection
                screenshotSection
                cacheSection
                SettingsStatsSection(cache: cache, stats: stats)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxHeight: 500)
        .onAppear { startPermissionPolling() }
        .onReceive(settingsStore.didOpenPanel) { startPermissionPolling() }
        .onReceive(settingsStore.didClosePanel) { stopMonitoring() }
        .onChange(of: settingsStore.recordingShortcut) {
            if !settingsStore.recordingShortcut { stopRecordingShortcut() }
        }
        .onDisappear { stopMonitoring() }
    }

    private func stopMonitoring() {
        stopRecordingShortcut()
        permissionPollTask?.cancel()
        permissionPollTask = nil
    }

    // MARK: - Screenshot section

    /// Screenshot-specific config: Vision OCR toggle + the recognition
    /// language set used when OCR mode is on. Sits between the hotkeys
    /// section and the cache section because it's a screenshot-flow
    /// concern but unrelated to either translation provider.
    private var screenshotSection: some View {
        SettingsSection(title: L.pick("Screenshot", "截图")) {
            SettingsToggleRow(
                title: L.pick("Read text on this Mac", "在本机识别文字"),
                subtitle: draft.screenshotUseVisionOCR
                    ? L.pick("The image stays here. If no text is found, you decide whether to send it", "图片留在本机，认不出字时才问你是否发图")
                    : L.pick("The image goes to your AI service, after you confirm each time", "每次先问你，同意后把图片发给 AI 服务"),
                isOn: $draft.screenshotUseVisionOCR,
                onChange: save
            )
            Divider().padding(.horizontal, 10)
            ocrLanguagesRow
                .opacity(draft.screenshotUseVisionOCR ? 1 : 0.4)
                .disabled(!draft.screenshotUseVisionOCR)
        }
    }

    /// Recognition-language picker. Selected languages render as removable
    /// chips inline; a trailing "+" button opens a menu with whatever
    /// languages aren't yet selected. Tap order = recognition priority,
    /// so the chip list doubles as a priority list.
    private var ocrLanguagesRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            SettingsLabel(
                title: L.pick("Languages in your screenshots", "截图里的语言"),
                subtitle: L.pick("Earlier ones are tried first", "排在前面的优先识别")
            )
            languageChipsRow
        }
        .settingsRowInsets()
    }

    private var languageChipsRow: some View {
        FlowLayoutWrapping(spacing: 4, runSpacing: 4) {
            ForEach(draft.ocrLanguages, id: \.self) { code in
                LanguageChip(
                    name: displayName(for: code),
                    onRemove: draft.ocrLanguages.count > 1
                        ? { removeOCRLanguage(code) }
                        : nil  // refuse to remove the last one
                )
            }
            addLanguageMenu
        }
    }

    private var addLanguageMenu: some View {
        let unselected = VisionOCRService.supportedLanguages
            .filter { !draft.ocrLanguages.contains($0.code) }
        return Menu {
            if unselected.isEmpty {
                Text(L.pick("All supported languages added", "已添加所有支持的语言"))
            } else {
                ForEach(unselected) { language in
                    Button(language.displayName) {
                        draft.ocrLanguages.append(language.code)
                        save()
                    }
                }
            }
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                Text(L.pick("Add", "添加"))
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.15), style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(unselected.isEmpty)
        .opacity(unselected.isEmpty ? 0.4 : 1)
    }

    private func displayName(for code: String) -> String {
        VisionOCRService.supportedLanguages.first(where: { $0.code == code })?.displayName ?? code
    }

    private func removeOCRLanguage(_ code: String) {
        draft.ocrLanguages.removeAll { $0 == code }
        if draft.ocrLanguages.isEmpty {
            // Should be unreachable thanks to the chip's onRemove gate, but
            // belt-and-braces: never let the user end up with zero
            // recognition languages because Vision wouldn't recognise
            // anything at all.
            draft.ocrLanguages = AppConfiguration.defaultOCRLanguages
        }
        save()
    }

    /// AI/API entry rows shown on the General page. Each row carries its
    /// enable toggle inline (so the user can flip a segment on/off without
    /// drilling in) plus a chevron to push the detail subpage.
    ///
    /// Order matches the live tooltip layout — API rows render above the
    /// AI section there, so we mirror that order here. Cheap visual
    /// continuity between settings and runtime.
    private var translatorNavSection: some View {
        SettingsSection(title: L.pick("Translators", "翻译方式")) {
            translatorNavRow(
                title: L.pick("Online translation", "在线翻译"),
                subtitle: apiSubtitle,
                isOn: $draft.apiEnabled,
                onTap: openAPIPage
            )
            Divider().padding(.horizontal, 10)
            translatorNavRow(
                title: L.pick("AI Translation", "AI 翻译"),
                subtitle: aiSubtitle,
                isOn: $draft.aiEnabled,
                onTap: openAIPage
            )
            Divider().padding(.horizontal, 10)
            SettingsNavRow(
                title: L.pick("Glossary", "术语表"),
                subtitle: L.pick("Always translate the terms you choose the same way", "指定词语的译法，每次都照用"),
                action: openGlossary
            )
        }
    }

    private var aiSubtitle: String {
        let trimmed = draft.textModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return L.pick("Model not configured", "尚未配置模型")
        }
        return trimmed
    }

    private var apiSubtitle: String {
        let names = draft.apiProviders.filter(\.enabled).map(\.settingsName)
        guard !names.isEmpty else { return L.pick("No service chosen yet", "还没有选择翻译服务") }
        let services = names.joined(separator: " · ")
        return draft.apiEnabled ? L.pick("Send text to \(services)", "文字发给 \(services)") : services
    }

    private func translatorNavRow(
        title: String,
        subtitle: String,
        isOn: Binding<Bool>,
        onTap: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .settingsTitle, spacing: 8) {
            Button(action: onTap) {
                SettingsLabel(title: title, subtitle: subtitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle(title, isOn: isOn.saving(save))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            Button(action: onTap) {
                SettingsChevron()
                    .frame(width: 14, height: 22, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L.pick("Configure \(title)", "配置\(title)"))
        }
        .settingsRowInsets()
    }

    // MARK: - Cache section

    private var cacheSection: some View {
        SettingsSection(title: L.pick("Cache", "缓存")) {
            SettingsToggleRow(
                title: L.pick("Reuse past translations", "缓存译文"),
                subtitle: L.pick("Text you translated before shows up right away", "译过的内容直接显示，不再重新请求"),
                isOn: $draft.cacheEnabled,
                onChange: save
            )
            Divider().padding(.horizontal, 10)
            SettingsNumberRow(
                title: L.pick("Days to keep", "保留天数"),
                subtitle: L.pick("Older translations are removed", "更早的译文自动清除"),
                value: $draft.cacheTTLDays,
                format: .number,
                onChange: debouncedSave
            )
            .opacity(draft.cacheEnabled ? 1 : 0.4)
            .disabled(!draft.cacheEnabled)
            Divider().padding(.horizontal, 10)
            SettingsNumberRow(
                title: L.pick("Translations to keep", "最多保留条数"),
                subtitle: L.pick("Beyond this, the least recently used go first", "超出后先清除最久没用的"),
                value: $draft.cacheMaxEntries,
                format: .number,
                onChange: debouncedSave
            )
            .opacity(draft.cacheEnabled ? 1 : 0.4)
            .disabled(!draft.cacheEnabled)
        }
    }

    // MARK: - Other sections (Permissions / General / Hotkeys)

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if secureInputActive {
                secureInputWarning
            }
            permissionsSectionInner
            Group {
                if let shortcutError {
                    SettingsNotice(text: shortcutError, isWarning: true)
                } else if recordingTarget != nil {
                    SettingsNotice(text: L.pick("Press a shortcut or Esc to cancel.", "按下新组合键，Esc 取消"))
                } else if draft.conflictingShortcuts {
                    SettingsNotice(
                        text: L.pick("These shortcuts match. Change one to use both.", "快捷键重复，请修改其中一个"), isWarning: true
                    )
                }
            }
            .padding(.horizontal, 4)
        }
    }

    /// Banner shown when some other app on the system has enabled macOS's
    /// `SecureEventInput` — most often 1Password during autofill, Terminal
    /// with "Secure Keyboard Entry" checked, or a focused password field.
    /// `SelectedTextProvider` won't read or copy the selection then, even
    /// with every permission granted, so the user doesn't chase one.
    private var secureInputWarning: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.shield.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(L.pick(
                    "Selected text can't be read right now",
                    "暂时读不到选中的文字"
                ))
                .font(.system(size: 12, weight: .semibold))
                Text(L.pick(
                    "macOS Secure Keyboard Entry is active. Common culprits: 1Password autofill, Terminal, or a focused password field.",
                    "macOS 安全键盘输入被占用。常见来源：1Password 自动填充、Terminal、密码输入框。"
                ))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.orange.opacity(0.25), lineWidth: 1)
        )
    }

    private var permissionsSectionInner: some View {
        SettingsSection(title: L.pick("Shortcuts & permissions", "快捷键与权限")) {
            SettingsPermissionRow(
                title: L.pick("Translate selection", "划词翻译"),
                usage: L.pick("Select text, then press the shortcut", "选中文字，再按快捷键"),
                permission: Permission.accessibility.name,
                granted: accessibilityTrusted,
                shortcut: draft.textHotKey.displayName,
                isRecording: recordingTarget == .text,
                record: { toggleRecording(.text) },
                openSettings: { PermissionGuide.shared.open(.accessibility) }
            )
            Divider().padding(.horizontal, 10)
            SettingsPermissionRow(
                title: L.pick("Translate screenshot", "截图翻译"),
                usage: L.pick("Press the shortcut, then drag over an area", "按快捷键，再框选要翻译的区域"),
                permission: Permission.screenRecording.name,
                granted: screenRecordingTrusted,
                shortcut: draft.screenshotHotKey.displayName,
                isRecording: recordingTarget == .screenshot,
                record: { toggleRecording(.screenshot) },
                openSettings: { PermissionGuide.shared.open(.screenRecording) }
            )
            Divider().padding(.horizontal, 10)
            HStack {
                Button(L.pick("Type or paste", "输入翻译")) { onInput("") }
                Spacer()
                Button(L.pick("Try a sample", "试译示例")) { onInput(draft.sampleText) }
            }
            .controlSize(.small)
            .settingsRowInsets()
        }
    }

    private var generalSection: some View {
        SettingsSection(title: L.pick("General", "通用")) {
            targetLanguageRow
            Divider().padding(.horizontal, 10)
            secondaryTargetLanguageRow
            Divider().padding(.horizontal, 10)
            uiLanguageRow
            Divider().padding(.horizontal, 10)
            appearanceRow
            Divider().padding(.horizontal, 10)
            launchAtLoginRow
            Divider().padding(.horizontal, 10)
            pinnedNoteFollowsRow
        }
    }

    private var targetLanguageRow: some View {
        languageRow(
            title: L.pick("Translate into", "目标语言"),
            subtitle: L.pick("Text is translated into this language", "平时把文字译成这种语言"),
            reverse: false
        )
    }

    private var secondaryTargetLanguageRow: some View {
        let name = TargetLanguagePreset.displayName(draft.targetLanguage)
        return languageRow(
            title: L.pick("Reverse translation", "反向翻译"),
            subtitle: L.pick("For text already in \(name)", "原文已是\(name)时，改译成这种语言"),
            reverse: true
        )
    }

    /// A saved free-form value not in the preset list is prepended above a
    /// divider so historical configs keep their selection visible.
    private func languageRow(title: String, subtitle: String, reverse: Bool) -> some View {
        let selection = Binding<String>(
            get: { reverse ? draft.secondaryTargetLanguage : draft.targetLanguage },
            set: { language in
                draft.selectLanguage(language, reverse: reverse)
                save()
            }
        )
        let isCustom = !selection.wrappedValue.isEmpty
            && !TargetLanguagePreset.all.contains(selection.wrappedValue)
        return SettingsMenuRow(title: title, subtitle: subtitle, selection: selection) {
            if reverse {
                Text(L.pick("Off", "关闭")).tag("")
                Divider()
            }
            if isCustom {
                Text(selection.wrappedValue).tag(selection.wrappedValue)
                Divider()
            }
            ForEach(TargetLanguagePreset.all, id: \.self) { preset in
                Text(TargetLanguagePreset.displayName(preset))
                    .tag(preset)
                    .disabled(reverse && preset == draft.targetLanguage)
            }
        }
        .disabled(settingsStore.overrides.locks(\.targetLanguage))
    }

    private var uiLanguageRow: some View {
        SettingsMenuRow(
            title: L.pick("Interface language", "界面语言"),
            subtitle: L.pick("Used in settings and the translation window", "设置和翻译浮窗显示的语言"),
            selection: $draft.uiLanguage.saving(save)
        ) {
            Text(L.pick("Same as macOS", "跟随系统")).tag(UILanguage.auto)
            Text("English").tag(UILanguage.english)
            Text("中文").tag(UILanguage.chinese)
        }
    }

    private var appearanceRow: some View {
        SettingsMenuRow(
            title: L.pick("Appearance", "外观"),
            subtitle: L.pick("Light or dark windows", "设置和翻译浮窗的明暗"),
            selection: $draft.appearanceMode.saving(save)
        ) {
            Text(L.pick("Same as macOS", "跟随系统")).tag(AppearanceMode.auto)
            Text(L.pick("Light", "浅色")).tag(AppearanceMode.light)
            Text(L.pick("Dark", "深色")).tag(AppearanceMode.dark)
        }
    }

    private var pinnedNoteFollowsRow: some View {
        SettingsToggleRow(
            title: L.pick("Pinned notes on all desktops", "固定的译文跟随桌面"),
            subtitle: L.pick("They follow you when you switch desktops", "用图钉固定后，切换桌面也能看到"),
            isOn: $draft.pinnedNoteFollowsAcrossSpaces,
            onChange: save
        )
    }

    private var launchAtLoginRow: some View {
        SettingsToggleRow(
            title: L.pick("Open at login", "开机自动启动"),
            subtitle: launchAtLoginSubtitle,
            isOn: Binding(get: { loginItem != .off }, set: { on in
                LoginItem.set(on)
                loginItem = LoginItem.state
            })
        )
    }

    /// After `register()` macOS may park the item in `.requiresApproval`
    /// and wait for the user to flip it on in Login Items themselves.
    private var launchAtLoginSubtitle: String {
        if loginItem == .needsApproval {
            return L.pick(
                "Approve atst under System Settings → General → Login Items",
                "请在 系统设置 → 通用 → 登录项 中批准 atst"
            )
        }
        return L.pick("atst is ready in the menu bar after you log in", "登录 Mac 后自动出现在菜单栏")
    }

    // MARK: - Hotkey recording

    private func toggleRecording(_ target: ShortcutTarget) {
        let wasRecording = recordingTarget == target
        stopRecordingShortcut()
        guard !wasRecording else { return }
        recordingTarget = target
        settingsStore.recordingShortcut = true
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard settingsStore.recordingShortcut else { return event }
            if event.keyCode == 53 {
                stopRecordingShortcut()
                return nil
            }
            guard let shortcut = KeyboardShortcutConfig(event: event) else {
                shortcutError = L.pick("Include a modifier key, such as Option.", "请同时按住 ⌥ 等修饰键")
                return nil
            }
            var updated = draft
            switch target {
            case .text: updated.textHotKey = shortcut
            case .screenshot: updated.screenshotHotKey = shortcut
            }
            guard !updated.conflictingShortcuts else {
                shortcutError = L.pick("Already in use. Try another shortcut or press Esc.", "快捷键重复，请换一个或按 Esc 取消")
                return nil
            }
            draft = updated
            stopRecordingShortcut()
            save()
            return nil
        }
    }

    private func stopRecordingShortcut() {
        recordingTarget = nil
        shortcutError = nil
        if settingsStore.recordingShortcut { settingsStore.recordingShortcut = false }
        if let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
            self.shortcutMonitor = nil
        }
    }

    // MARK: - Permission polling

    private func refreshPermissionStatus() {
        accessibilityTrusted = PermissionChecker.isAccessibilityTrusted
        loginItem = LoginItem.state
        screenRecordingTrusted = PermissionChecker.isScreenRecordingTrusted
        secureInputActive = IsSecureEventInputEnabled()
    }

    private func startPermissionPolling() {
        refreshPermissionStatus()
        permissionPollTask?.cancel()
        permissionPollTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                if !Task.isCancelled { refreshPermissionStatus() }
            }
        }
    }
}

/// Curated list of common translation targets. Aims to cover the languages
/// atst's typical users (CN / EN-centric developers) are most likely to
/// translate into; the underlying provider accepts any of these strings.
/// For API providers (Google / Microsoft) `LanguageCode.bcp47` maps each
/// display string to the right BCP-47 code under the hood.
enum TargetLanguagePreset {
    static let all: [String] = [
        "简体中文",
        "繁體中文",
        "English",
        "日本語",
        "한국어",
        "Français",
        "Deutsch",
        "Español",
        "Italiano",
        "Português",
        "Русский"
    ]

    /// Languages a source text can be read as. Chinese appears once because
    /// services tell the scripts apart on their own.
    static let sourceCodes: [String] = all.compactMap(primaryCode).reduce(into: []) { codes, code in
        if !codes.contains(code) { codes.append(code) }
    }

    static func primaryCode(_ language: String) -> String? {
        LanguageCode.bcp47(from: language).map(LanguageDetector.primary)
    }

    /// Name in the interface language. A custom language typed in an older
    /// version is shown as it was entered.
    static func displayName(_ language: String) -> String {
        switch LanguageCode.bcp47(from: language) {
        case "zh-CN": return L.pick("Simplified Chinese", "简体中文")
        case "zh-TW": return L.pick("Traditional Chinese", "繁体中文")
        case let code?: return LanguageDetector.displayName(for: code)
        case nil: return language
        }
    }
}

/// Small removable pill used to display selected OCR languages. Reads as a
/// chip / tag — recognisable from countless modern settings UIs. The ×
/// button only renders when `onRemove` is set, so callers can disable
/// removal (e.g. for the last remaining language to keep OCR functional).
private struct LanguageChip: View {
    let name: String
    let onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Text(name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .frame(width: 12, height: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.tertiary)
                .help(L.pick("Remove", "移除"))
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, onRemove == nil ? 7 : 4)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.08))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }
}

/// Lightweight flow layout (wrap-to-next-line) used by the OCR language
/// chips row. Built on SwiftUI's native `Layout` protocol — available on
/// our deployment target so the implementation stays short.
private struct FlowLayoutWrapping: Layout {
    var spacing: CGFloat = 4
    var runSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                y += rowHeight + runSpacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            totalWidth = max(totalWidth, x)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : totalWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // Two passes: row-break the children first so we know each row's
        // max height, then place each child vertically centered within
        // its row. Single-pass placement (place top-aligned as we go)
        // was visibly wrong for heterogeneous rows — the OCR chip with
        // an embedded × hit-target sits 2pt taller than the "+ 添加"
        // menu pill, so they ended up top-aligned but center-misaligned.
        var rows: [[Int]] = [[]]
        var rowHeights: [CGFloat] = [0]
        var x: CGFloat = 0
        for (idx, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.width, x > 0 {
                rows.append([])
                rowHeights.append(0)
                x = 0
            }
            rows[rows.count - 1].append(idx)
            rowHeights[rowHeights.count - 1] = max(rowHeights[rowHeights.count - 1], size.height)
            x += size.width + spacing
        }

        var y: CGFloat = bounds.minY
        for (rowIdx, row) in rows.enumerated() {
            let rowHeight = rowHeights[rowIdx]
            var rowX: CGFloat = bounds.minX
            for idx in row {
                let subview = subviews[idx]
                let size = subview.sizeThatFits(.unspecified)
                let dy = (rowHeight - size.height) / 2
                subview.place(at: CGPoint(x: rowX, y: y + dy), proposal: ProposedViewSize(size))
                rowX += size.width + spacing
            }
            y += rowHeight + runSpacing
        }
    }
}
