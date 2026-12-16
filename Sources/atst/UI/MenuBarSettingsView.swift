import Accessibility
import AppKit
import SwiftUI

struct MenuBarSettingsView: View {
    @ObservedObject var settingsStore: SettingsStore
    @ObservedObject var updateChecker: UpdateChecker
    @ObservedObject var cache: TranslationCache
    @ObservedObject var stats: TranslationStats
    var onInput: (String) -> Void
    var onQuit: () -> Void

    @State private var draft: AppConfiguration
    @State private var saveError: String?
    @State private var saveDebounceTask: Task<Void, Never>?
    @State private var routeStack: [SettingsRoute] = []
    @State private var confirmReset = false
    @State private var glossaryID = UUID()

    private let panelWidth: CGFloat = 360

    init(
        settingsStore: SettingsStore,
        updateChecker: UpdateChecker,
        cache: TranslationCache? = nil,
        stats: TranslationStats? = nil,
        onInput: @escaping (String) -> Void = { _ in },
        onQuit: @escaping () -> Void
    ) {
        self.settingsStore = settingsStore
        self.updateChecker = updateChecker
        self.cache = cache ?? .shared
        self.stats = stats ?? .shared
        self.onInput = onInput
        self.onQuit = onQuit
        _draft = State(initialValue: settingsStore.configuration)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            page
                .disabled(settingsStore.loadError != nil || updateChecker.isUpdating)
            Divider()
            footer
                .disabled(updateChecker.isUpdating)
        }
        .frame(width: panelWidth)
        // Match the live tooltip + pinned notes: native Liquid Glass on
        // macOS 26+ with Swift 6.2+, falling back to the AppKit `.menu`
        // material on older systems. Border `.none` because the panel's
        // NSPanel chrome already provides shadow + rounded edges via the
        // host view layer (StatusBarController.makePanel).
        .modifier(AdaptiveGlassSurface(
            cornerRadius: 14,
            fallbackMaterial: .menu,
            border: .none
        ))
        .onChange(of: settingsStore.configuration) { _, configuration in draft = configuration }
        .onChange(of: settingsStore.requestedPage, initial: true) { _, destination in
            guard let destination else { return }
            if destination == .glossary { glossaryID = UUID() }
            routeStack = destination == .general ? [] : [destination]
            settingsStore.requestedPage = nil
        }
        .onReceive(settingsStore.didClosePanel) { finishPanelSession() }
        .onDisappear { finishPanelSession() }
        .onChange(of: updateChecker.manualCheckState) { previous, state in
            if let message = manualCheckMessage {
                AccessibilityNotification.Announcement(message).post()
            } else if previous == .checking, state == .idle, updateChecker.hasUpdate {
                AccessibilityNotification.Announcement(L.pick("Update available", "有可用更新")).post()
            }
        }
        .task(id: updateChecker.manualCheckState) {
            let state = updateChecker.manualCheckState
            guard state == .upToDate || state == .failed else { return }
            do { try await Task.sleep(for: .seconds(state == .upToDate ? 3 : 8)) } catch { return }
            if updateChecker.manualCheckState == state { updateChecker.clearManualCheckFeedback() }
        }
        .alert(L.pick("Reset all settings?", "重置全部设置？"), isPresented: $confirmReset) {
            Button(L.pick("Reset", "重置"), role: .destructive) {
                draft = draft.resettingPreferences
                save()
            }
            Button(L.pick("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L.pick(
                "Your service addresses, credentials, models and glossary will be kept. Shortcuts, translation preferences and other settings will reset.",
                "保留服务地址、访问凭据、模型和术语表。快捷键、翻译偏好等将恢复默认值。"
            ))
        }
    }

    @ViewBuilder
    private var page: some View {
        switch currentRoute {
        case .none, .general:
            SettingsGeneralPage(
                draft: $draft,
                settingsStore: settingsStore,
                cache: cache,
                stats: stats,
                save: save,
                debouncedSave: debouncedSave,
                onInput: onInput,
                openAIPage: { routeStack.append(.ai) },
                openAPIPage: { routeStack.append(.online) },
                openGlossary: { routeStack.append(.glossary) }
            )
        case .ai:
            SettingsAIPage(
                draft: $draft,
                settingsStore: settingsStore,
                save: save,
                debouncedSave: debouncedSave,
                openPromptsPage: { routeStack.append(.translationPrompts) }
            )
        case .online:
            SettingsAPIPage(draft: $draft, save: save, debouncedSave: debouncedSave)
        case .translationPrompts:
            SettingsPromptsPage(draft: $draft, settingsStore: settingsStore, save: save, debouncedSave: debouncedSave)
        case .glossary:
            GlossaryPage(draft: $draft, save: save, initialEntry: $settingsStore.pendingTerm)
                .id(glossaryID)
        }
    }

    private var currentRoute: SettingsRoute? { routeStack.last }

    // MARK: - Header / Footer

    private var header: some View {
        HStack(spacing: 8) {
            if !routeStack.isEmpty {
                Button {
                    flushPendingSave()
                    _ = routeStack.popLast()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L.pick("Back", "返回"))
            }

            if routeStack.isEmpty {
                rootTitleLabel
            } else {
                Text(headerTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            Spacer()

            if routeStack.isEmpty {
                if let message = manualCheckMessage {
                    if updateChecker.manualCheckState == .failed {
                        Button(message, action: updateChecker.checkManually)
                            .buttonStyle(.link)
                            .font(.system(size: 11))
                    } else {
                        Text(message)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                if updateChecker.hasUpdate || updateChecker.isUpdating {
                    updateButton
                }
                Button {
                    flushPendingSave()
                    onQuit()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(updateChecker.isUpdating)
                .help(L.pick("Quit \(Branding.appName)", "退出 \(Branding.appName)"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var rootTitleLabel: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Branding.appName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
            Menu {
                Button(L.pick("Check for Updates", "检查更新"), action: updateChecker.checkManually)
                    .disabled(updateChecker.manualCheckState == .unavailable || updateChecker.manualCheckState == .checking)
                Button(L.pick("View Release Notes", "查看发布说明")) {
                    NSWorkspace.shared.open(Branding.currentReleaseURL)
                }
            } label: {
                Text(Branding.versionDisplay)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(updateChecker.manualCheckState == .unavailable
                  ? L.pick("View release notes", "查看发布说明")
                  : L.pick("Check for updates or view release notes", "检查更新或查看发布说明"))
        }
    }

    private var manualCheckMessage: String? {
        switch updateChecker.manualCheckState {
        case .checking: return L.pick("Checking…", "正在检查…")
        case .upToDate: return L.pick("Up to date", "已是最新版本")
        case .failed: return L.pick("Check failed · Retry", "检查失败，重试")
        case .idle, .unavailable: return nil
        }
    }

    @ViewBuilder
    private var updateButton: some View {
        let version = updateChecker.availableVersion.map { "v" + $0 }
        let hint = L.pick(
            "Install \(version ?? "the update") and restart \(Branding.appName)",
            "安装 \(version ?? "新版") 并重启 \(Branding.appName)"
        )
        if updateChecker.isUpdating {
            updateLabel
                .accessibilityElement(children: .combine)
                .accessibilityValue(Text(updateChecker.progress?.formatted(.percent) ?? L.pick("Updating", "正在更新")))
                .help(hint)
        } else {
            Button {
                if let editor = NSApp.currentEvent?.window?.firstResponder as? NSTextView,
                   editor.window?.makeFirstResponder(nil) == false { return }
                if draft != settingsStore.configuration || saveDebounceTask != nil || saveError != nil {
                    save()
                    guard saveError == nil else { return }
                }
                updateChecker.install()
            } label: {
                updateLabel
            }
            .buttonStyle(.plain)
            .help(hint)
            .accessibilityHint(Text(hint))
        }
    }

    private var updateLabel: some View {
        HStack(spacing: 4) {
            ZStack {
                if !updateChecker.isUpdating {
                    Circle().frame(width: 5, height: 5)
                } else {
                    Circle().stroke(.orange.opacity(0.25), lineWidth: 1.5)
                    if let progress = updateChecker.progress, progress > 0 {
                        updateArc(progress).rotationEffect(.degrees(-90))
                    } else {
                        updateArc(0.66)
                            .phaseAnimator([false, true]) { arc, rotating in
                                arc.rotationEffect(.degrees(rotating ? 360 : 0))
                            } animation: { rotating in
                                rotating ? .linear(duration: 0.85) : nil
                            }
                    }
                }
            }
            .frame(width: 10, height: 10)
            .accessibilityHidden(true)
            Text(L.pick("Update", "更新"))
                .font(.system(size: 10, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(.orange.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(.orange.opacity(0.3), lineWidth: 0.5))
    }

    private func updateArc(_ fraction: Double) -> some View {
        Circle().trim(from: 0, to: fraction)
            .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
    }

    private var headerTitle: String {
        switch currentRoute {
        case .none, .general: return Branding.appName
        case .ai: return L.pick("AI Translation", "AI 翻译")
        case .online: return L.pick("Online Translation", "在线翻译")
        case .glossary: return L.pick("Glossary", "术语表")
        case .translationPrompts: return L.pick("Translation Preferences", "翻译偏好")
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let message = settingsStore.loadError?.errorDescription ?? saveError {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).lineLimit(2)
                Spacer()
                Button(L.pick("Retry", "重试")) {
                    if settingsStore.loadError != nil {
                        settingsStore.reload()
                    } else {
                        save()
                    }
                }
            } else {
                if routeStack.isEmpty, let message = updateChecker.failureMessage {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(message).lineLimit(2).help(message)
                } else {
                    Text(saveStatus).foregroundStyle(.secondary)
                }
                Spacer()
                if routeStack.isEmpty {
                    Button(L.pick("Reset all settings", "重置全部设置")) { confirmReset = true }
                }
            }
        }
        .font(.system(size: 11))
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var saveStatus: String {
        if saveDebounceTask != nil { return L.pick("Saving…", "正在保存…") }
        if currentRoute == .glossary {
            return L.pick("Add or update to save a term", "点击「添加」或「更新译法」保存")
        }
        if !settingsStore.overrides.isEmpty {
            return L.pick("Launch overrides are temporary", "启动时指定的选项仅本次生效")
        }
        if let timestamp = settingsStore.lastSavedAt {
            let time = timestamp.formatted(date: .omitted, time: .standard)
            return L.pick("Saved at \(time)", "已保存 · \(time)")
        }
        return L.pick("Changes save automatically", "更改自动保存")
    }

    private func save() {
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        do {
            try settingsStore.save(draft)
            draft = settingsStore.configuration
            saveError = nil
        } catch {
            saveError = (error as? SettingsError)?.errorDescription ?? L.pick("Unable to save settings", "设置保存失败")
        }
    }

    private func finishPanelSession() {
        updateChecker.clearManualCheckFeedback()
        flushPendingSave()
    }

    private func flushPendingSave() {
        if saveDebounceTask != nil { save() }
    }

    private func debouncedSave() {
        saveDebounceTask?.cancel()
        saveDebounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { save() }
        }
    }
}
