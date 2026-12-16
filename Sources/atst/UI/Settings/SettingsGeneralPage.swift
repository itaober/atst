import AppKit
import Carbon
import ServiceManagement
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
    @State private var screenRecordingTrusted = PermissionChecker.isScreenRecordingTrusted
    /// `IsSecureEventInputEnabled()` — when another app puts the system
    /// into Secure Keyboard Entry mode, our hotkeys silently break even
    /// though all three TCC perms are granted. Polling this lets the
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
                title: L.pick("Read text on this Mac", "本机识字"),
                subtitle: draft.screenshotUseVisionOCR
                    ? L.pick("Send recognized text. Ask before sending images.", "先翻译文字，发图前会询问")
                    : L.pick("Ask before sending each screenshot to AI.", "每次将截图发给 AI 前都会询问"),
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
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L.pick("Recognition languages", "识别语言"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(L.pick(
                        "Tried in order. Add the languages you often capture.",
                        "按添加顺序优先识别"
                    ))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
            }
            languageChipsRow
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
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
        .menuStyle(.borderlessButton)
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
                subtitle: L.pick("Save preferred translations", "保存常用词的固定译法"),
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
        guard !names.isEmpty else { return L.pick("Choose a service", "选择翻译源") }
        let services = names.joined(separator: " · ")
        return draft.apiEnabled ? L.pick("Send text to \(services)", "文字发给 \(services)") : services
    }

    private func translatorNavRow(
        title: String,
        subtitle: String,
        isOn: Binding<Bool>,
        onTap: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Toggle(title, isOn: isOn.saving(save))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
            Button(action: onTap) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L.pick("Configure \(title)", "配置\(title)"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    // MARK: - Cache section

    private var cacheSection: some View {
        SettingsSection(title: L.pick("Cache", "缓存")) {
            SettingsToggleRow(
                title: L.pick("Enable cache", "开启缓存"),
                subtitle: L.pick(
                    "Save translations locally. Repeat lookups skip the network.",
                    "本地保存翻译结果，相同查询直接复用。"
                ),
                isOn: $draft.cacheEnabled,
                onChange: save
            )
            Divider().padding(.horizontal, 10)
            cacheNumberRow(
                title: L.pick("Days to keep", "保留天数"),
                subtitle: L.pick(
                    "Older entries are discarded automatically.",
                    "超过天数的条目会自动清除。"
                ),
                value: $draft.cacheTTLDays
            )
            .opacity(draft.cacheEnabled ? 1 : 0.4)
            .disabled(!draft.cacheEnabled)
            Divider().padding(.horizontal, 10)
            cacheNumberRow(
                title: L.pick("Max entries", "缓存上限"),
                subtitle: L.pick(
                    "Once reached, the least recently used entries are removed.",
                    "达到上限后，按最久未用清除。"
                ),
                value: $draft.cacheMaxEntries
            )
            .opacity(draft.cacheEnabled ? 1 : 0.4)
            .disabled(!draft.cacheEnabled)
        }
    }

    private func cacheNumberRow(
        title: String,
        subtitle: String,
        value: Binding<Int>
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            TextField(title, value: value.saving(debouncedSave), format: .number)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    // MARK: - Other sections (Permissions / General / Hotkeys)

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if secureInputActive {
                secureInputWarning
            }
            permissionsSectionInner
            if let shortcutError {
                Text(shortcutError).font(.system(size: 11)).foregroundStyle(.orange)
            } else if recordingTarget != nil {
                Text(L.pick("Press a shortcut or Esc to cancel.", "按下新组合键，Esc 取消"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if draft.conflictingShortcuts {
                Text(L.pick("These shortcuts match. Change one to use both.", "快捷键重复，请修改其中一个"))
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
    }

    /// Banner shown when some other app on the system has enabled macOS's
    /// `SecureEventInput` — most often 1Password during autofill, Terminal
    /// with "Secure Keyboard Entry" checked, or a focused password field.
    /// When secure input is active **every** CGEventTap stops receiving
    /// keyDown events globally, so atst's hotkeys silently break even
    /// though every TCC perm is granted. The warning saves the user from
    /// chasing a non-existent permission bug.
    private var secureInputWarning: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.shield.fill")
                .foregroundStyle(.orange)
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(L.pick(
                    "Hotkeys blocked by another app",
                    "快捷键被其他 App 拦截"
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
                requirement: L.pick("Accessibility for shortcuts", "快捷键需辅助功能"),
                granted: accessibilityTrusted,
                shortcut: draft.textHotKey.displayName,
                isRecording: recordingTarget == .text,
                record: { toggleRecording(.text) },
                openSettings: PermissionChecker.openAccessibilitySettings
            )
            Divider().padding(.horizontal, 10)
            SettingsPermissionRow(
                title: L.pick("Translate screenshot", "截图翻译"),
                requirement: L.pick("Screen recording for capture", "仅截图需屏幕录制"),
                granted: screenRecordingTrusted,
                shortcut: draft.screenshotHotKey.displayName,
                isRecording: recordingTarget == .screenshot,
                record: { toggleRecording(.screenshot) },
                openSettings: PermissionChecker.openScreenRecordingSettings
            )
            Divider().padding(.horizontal, 10)
            HStack {
                Button(L.pick("Type or paste", "输入翻译")) { onInput("") }
                Spacer()
                Button(L.pick("Try a sample", "试译示例")) { onInput(draft.sampleText) }
            }
            .controlSize(.small)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }

    private var generalSection: some View {
        SettingsSection(title: L.pick("General", "通用")) {
            // Every row shares the same horizontal layout — label (+
            // optional subtitle) on the left, control pinned to the right
            // edge — so the section has a consistent visual rhythm rather
            // than mixing "label above" and "label beside" patterns.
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

    /// Width applied to every right-aligned control in the General
    /// section (target-language popup, segmented pickers). Picking a single
    /// value gives the section a vertical guideline that the eye can
    /// follow down the right edge. 170pt comfortably fits the longest
    /// preset label ("繁體中文") at .small picker size with breathing room.
    private let generalControlWidth: CGFloat = 170

    private var targetLanguageRow: some View {
        languagePickerRow(
            title: L.pick("Translate into", "目标语言"),
            subtitle: nil,
            reverse: false
        )
        .disabled(settingsStore.overrides.locks(\.targetLanguage))
    }

    private var secondaryTargetLanguageRow: some View {
        let name = LanguageCode.bcp47(from: draft.targetLanguage)
            .map { LanguageDetector.displayName(for: $0) } ?? draft.targetLanguage
        return languagePickerRow(
            title: L.pick("Reverse translation", "反向翻译"),
            subtitle: L.pick("When the source is \(name)", "原文是\(name)时译成"),
            reverse: true
        )
        .disabled(settingsStore.overrides.locks(\.targetLanguage))
    }

    /// Native SwiftUI `Picker` so the chevron / hover background / focus
    /// ring come from AppKit. A saved free-form value not in the preset list
    /// is prepended above a divider so historical configs keep their
    /// selection visible.
    ///
    /// `.menu`-style Pickers don't stretch to fill `.frame(width:)` — the
    /// popup button hugs its longest option label — so the picker sits in a
    /// trailing-aligned fixed-width container to share the right edge with
    /// the segmented controls below.
    private func languagePickerRow(title: String, subtitle: String?, reverse: Bool) -> some View {
        let selection = Binding<String>(
            get: { reverse ? draft.secondaryTargetLanguage : draft.targetLanguage },
            set: { language in
                draft.selectLanguage(language, reverse: reverse)
                save()
            }
        )
        let isCustom = !selection.wrappedValue.isEmpty
            && !TargetLanguagePreset.all.contains(selection.wrappedValue)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Picker(title, selection: selection) {
                    if reverse {
                        Text(L.pick("Off", "关闭")).tag("")
                        Divider()
                    }
                    if isCustom {
                        Text(selection.wrappedValue).tag(selection.wrappedValue)
                        Divider()
                    }
                    ForEach(TargetLanguagePreset.all, id: \.self) { preset in
                        Text(preset)
                            .tag(preset)
                            .disabled(reverse && preset == draft.targetLanguage)
                    }
                }
                .labelsHidden()
                // .small (not .mini): the language is the most-changed value
                // in this section, so its text should read as clearly as
                // the row label next to it.
                .controlSize(.small)
                .fixedSize()
            }
            .frame(width: generalControlWidth, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private var uiLanguageRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L.pick("Interface Language", "界面语言"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                Text(L.pick("Auto follows the system", "自动跟随系统"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            // Same right-aligned container as targetLanguageRow:
            // `.pickerStyle(.segmented).frame(width:)` doesn't force the
            // control to expand to the requested width — it hugs its
            // segment-content widths instead, so a row with longer
            // labels (e.g. "English") would render visibly wider than a
            // row with shorter labels (e.g. "浅色"). Wrapping in a
            // Spacer + fixed-width trailing container pins the right
            // edge of every General-section control to the same x.
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Picker(L.pick("Interface language", "界面语言"), selection: $draft.uiLanguage.saving(save)) {
                    Text(L.pick("Auto", "自动")).tag(UILanguage.auto)
                    Text("English").tag(UILanguage.english)
                    Text("中文").tag(UILanguage.chinese)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .fixedSize()
            }
            .frame(width: generalControlWidth, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private var appearanceRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L.pick("Appearance", "外观"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                Text(L.pick("Auto follows the system", "自动跟随系统"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            // Same right-aligned container as uiLanguageRow — segmented
            // pickers hug their segment-content widths, so different
            // labels per row produce different physical widths unless
            // pinned to a trailing-aligned fixed-width parent.
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Picker(L.pick("Appearance", "外观"), selection: $draft.appearanceMode.saving(save)) {
                    Text(L.pick("Auto", "自动")).tag(AppearanceMode.auto)
                    Text(L.pick("Light", "浅色")).tag(AppearanceMode.light)
                    Text(L.pick("Dark", "深色")).tag(AppearanceMode.dark)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .fixedSize()
            }
            .frame(width: generalControlWidth, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private var pinnedNoteFollowsRow: some View {
        SettingsToggleRow(
            title: L.pick("Notes on all desktops", "便签跨桌面显示"),
            subtitle: L.pick(
                "Keep pinned notes visible after switching Space",
                "切换桌面后便签依然可见"
            ),
            isOn: $draft.pinnedNoteFollowsAcrossSpaces,
            onChange: save
        )
    }

    private var launchAtLoginRow: some View {
        SettingsToggleRow(
            title: L.pick("Launch at login", "登录时自动启动"),
            subtitle: launchAtLoginSubtitle,
            isOn: $draft.launchAtLogin,
            onChange: save
        )
    }

    /// After `register()` macOS may park the item in `.requiresApproval`
    /// and wait for the user to flip it on in Login Items themselves.
    private var launchAtLoginSubtitle: String {
        if draft.launchAtLogin, SMAppService.mainApp.status == .requiresApproval {
            return L.pick(
                "Approve atst under System Settings → General → Login Items",
                "请在 系统设置 → 通用 → 登录项 中批准 atst"
            )
        }
        return L.pick("Start atst in the menu bar when you log in", "登录后自动在菜单栏启动")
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
