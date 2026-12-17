import AppKit
import ApplicationServices
import Combine
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settingsStore = SettingsStore()
    private let updateChecker = UpdateChecker()
    private lazy var viewModel = TranslatorViewModel(settingsStore: settingsStore)
    private lazy var panelController: FloatingPanelController = FloatingPanelController(
        viewModel: viewModel,
        onOpenSettings: { [weak self] in
            self?.statusBarController.openSettings()
        },
        onSubmitInput: { [weak self] text in
            self?.translateText(text)
        },
        onRetake: { [weak self] in
            self?.translateScreenshot()
        },
        onDismiss: { [weak self] in
            self?.cancelInput()
        }
    )
    private lazy var statusBarController = StatusBarController(
        settingsStore: settingsStore,
        updateChecker: updateChecker,
        onInput: { [weak self] text in
            self?.openInput(text)
        },
        onQuit: { NSApp.terminate(nil) }
    )
    private let screenshotProvider = ScreenshotProvider()
    private let hotKeyMonitor = GlobalHotKeyMonitor()
    private var cancellables = Set<AnyCancellable>()
    private var accessibilityWatchTimer: Timer?
    private var didLogMissingPermission = false
    private var inputTask: Task<Void, Never>?
    private var waitingForSelection = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // AppKit's tooltip delay in milliseconds, for atst only. The icon-only
        // header buttons need their names sooner than the system default.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 500])
        NSApp.setActivationPolicy(.accessory)
        hotKeyMonitor.onEscape = { [weak self] in
            guard let self else { return false }
            if self.panelController.closeIfVisible() { return true }
            guard self.waitingForSelection else { return false }
            self.cancelInput()
            return true
        }
        hotKeyMonitor.isRecordingShortcut = { [weak self] in
            self?.settingsStore.recordingShortcut == true
        }
        var previous: AppConfiguration?
        settingsStore.$configuration
            .sink { [weak self] configuration in
                self?.apply(configuration, replacing: previous)
                previous = configuration
            }
            .store(in: &cancellables)
        _ = statusBarController
        promptForAccessibilityIfNeeded()
        startAccessibilityWatch()
        updateChecker.canRelaunch = { [weak self] in
            guard let self else { return false }
            if let task = self.inputTask, !task.isCancelled { return false }
            return !self.panelController.hasUnfinishedWork
        }
        updateChecker.startAutomaticChecks()
    }

    private func apply(_ configuration: AppConfiguration, replacing previous: AppConfiguration?) {
        if previous?.uiLanguage != configuration.uiLanguage {
            L.override = configuration.uiLanguage
            configureMainMenu()
        }
        if previous?.appearanceMode != configuration.appearanceMode {
            applyAppearance(configuration.appearanceMode)
        }
        if previous?.textHotKey != configuration.textHotKey || previous?.screenshotHotKey != configuration.screenshotHotKey {
            configureHotKeys(configuration)
            ensureHotKeyMonitorRunning()
        }
        if previous?.cacheEnabled != configuration.cacheEnabled || previous?.cacheTTLDays != configuration.cacheTTLDays ||
            previous?.cacheMaxEntries != configuration.cacheMaxEntries {
            applyCacheSettings(configuration)
        }
        if previous?.launchAtLogin != configuration.launchAtLogin {
            applyLaunchAtLogin(configuration.launchAtLogin)
        }
        if configuration.aiEnabled && (previous?.aiEnabled != true || previous?.baseURL != configuration.baseURL) {
            OpenAICompatibleClient.prewarm(configuration: configuration)
        }
        if configuration.screenshotUseVisionOCR && previous?.screenshotUseVisionOCR != true {
            VisionOCRService.prewarm()
        }
    }

    /// Sync the login-item registration with the setting. Idempotent: only
    /// touches SMAppService when the desired state differs from the current
    /// one, so every unrelated settings save doesn't hit the service.
    private func applyLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        let registered = service.status == .enabled || service.status == .requiresApproval
        guard enabled != registered else { return }
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            AppLogger.log("launch at login \(enabled ? "registered" : "unregistered") status=\(service.status.rawValue)")
        } catch {
            // Expected for `swift run` builds (no bundle to register).
            AppLogger.log("Could not update login item")
        }
    }

    private func applyCacheSettings(_ configuration: AppConfiguration) {
        TranslationCache.shared.configure(
            enabled: configuration.cacheEnabled,
            ttlDays: configuration.cacheTTLDays,
            maxEntries: configuration.cacheMaxEntries
        )
    }

    private func applyAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .auto:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard updateChecker.isRelaunching, !updateChecker.canRelaunch() else { return .terminateNow }
        updateChecker.relaunchWasCancelled()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLogger.log("atst terminating")
        updateChecker.stopAutomaticChecks()
        accessibilityWatchTimer?.invalidate()
        accessibilityWatchTimer = nil
        cancelInput()
        viewModel.cancelTranslation()
        hotKeyMonitor.stop()
    }

    private func cancelInput() {
        inputTask?.cancel()
        waitingForSelection = false
    }

    private func startInput(waitingForSelection: Bool, _ read: @escaping @MainActor () async throws -> Void) {
        let previous = inputTask
        cancelInput()
        viewModel.cancelTranslation()
        self.waitingForSelection = waitingForSelection
        inputTask = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled {
                    self.waitingForSelection = false
                    self.inputTask = nil
                }
            }
            do {
                try await read()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                switch error {
                case AppError.noSelectedText:
                    self.panelController.showInput(anchor: .mouse)
                case AppError.screenshotCancelled:
                    break
                default:
                    self.viewModel.showError(error)
                    self.panelController.show(anchor: .mouse, activate: false)
                }
            }
        }
    }

    private func translateSelection() {
        startInput(waitingForSelection: true) { [weak self] in
            guard let self else { return }
            guard PermissionChecker.isAccessibilityTrusted else { throw AppError.accessibilityPermissionRequired }
            let selection = try await self.viewModel.readCurrentSelection()
            try Task.checkCancellation()
            self.viewModel.translateSelection(selection)
            self.panelController.show(anchor: selection.anchorRect.map { .rect($0) } ?? .mouse, activate: false)
        }
    }

    private func translateScreenshot() {
        panelController.close()
        statusBarController.close()
        startInput(waitingForSelection: false) { [weak self] in
            guard let self else { return }
            guard PermissionChecker.isScreenRecordingTrusted || CGRequestScreenCaptureAccess() else {
                throw AppError.screenRecordingPermissionRequired
            }
            let capture = try await self.screenshotProvider.captureInteractiveScreenshot()
            try Task.checkCancellation()
            let anchor = capture.recognisedRect.map(FloatingPanelAnchor.rect) ?? .point(capture.anchorPoint)
            let config = self.settingsStore.configuration
            guard config.screenshotUseVisionOCR else {
                self.viewModel.requestImageTranslation(capture)
                self.panelController.show(anchor: anchor, activate: false)
                return
            }

            self.viewModel.beginScreenshotOCR()
            self.panelController.show(anchor: anchor, activate: false)
            let recognition = try? await VisionOCRService.recognize(
                imageData: capture.imageData,
                languages: config.ocrLanguages
            )
            try Task.checkCancellation()
            if let recognition, recognition.hasText {
                self.viewModel.translateSelection(
                    SelectedText(text: recognition.text, anchorRect: nil),
                    ocrLines: recognition.lines
                )
            } else {
                self.viewModel.requestImageTranslation(capture)
            }
        }
    }

    private func openInput(_ text: String) {
        cancelInput()
        viewModel.cancelTranslation()
        panelController.showInput(anchor: .mouse, text: text, fromSettings: true)
    }

    private func translateText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        cancelInput()
        viewModel.submitInput(trimmed)
    }

    private func configureHotKeys(_ configuration: AppConfiguration) {
        hotKeyMonitor.update(bindings: [
            GlobalHotKeyMonitor.Binding(
                keyCode: configuration.textHotKey.keyCode,
                modifiers: configuration.textHotKey.modifiers
            ) { [weak self] in
                self?.translateSelection()
            },
            GlobalHotKeyMonitor.Binding(
                keyCode: configuration.screenshotHotKey.keyCode,
                modifiers: configuration.screenshotHotKey.modifiers
            ) { [weak self] in
                self?.translateScreenshot()
            }
        ])
    }

    private func promptForAccessibilityIfNeeded() {
        guard PermissionChecker.shouldRequestAccessibilityOnLaunch(
            defaults: .standard, isTrusted: PermissionChecker.isAccessibilityTrusted
        ) else { return }
        PermissionChecker.requestAccessibility()
        statusBarController.openSettings()
    }

    /// Attempt to bring up the global hotkey tap. Silent — if it fails
    /// (most commonly because Accessibility is not granted), we log once
    /// and return. The user discovers the issue through the permissions
    /// section of the settings panel, which is the canonical place to
    /// manage grants.
    private func ensureHotKeyMonitorRunning() {
        if hotKeyMonitor.start() {
            didLogMissingPermission = false
            return
        }

        if !didLogMissingPermission {
            AppLogger.log("hotkey monitor unavailable; accessibility permission required")
            didLogMissingPermission = true
        }
    }

    private func startAccessibilityWatch() {
        accessibilityWatchTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if !PermissionChecker.isAccessibilityTrusted {
                    if self.hotKeyMonitor.eventTap != nil { self.hotKeyMonitor.stop() }
                    return
                }
                self.hotKeyMonitor.reenableIfNeeded()
                if self.hotKeyMonitor.eventTap == nil {
                    self.ensureHotKeyMonitorRunning()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        accessibilityWatchTimer = timer
    }

    private func configureMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: Branding.appName)
        appMenu.addItem(
            withTitle: L.pick("Quit \(Branding.appName)", "退出 \(Branding.appName)"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: L.pick("Edit", "编辑"))
        editMenu.addItem(withTitle: L.pick("Cut", "剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L.pick("Copy", "复制"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L.pick("Paste", "粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L.pick("Select All", "全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
