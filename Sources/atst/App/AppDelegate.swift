import AppKit
import ApplicationServices
import Combine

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
        },
        onGrantPermission: { [weak self] permission in
            self?.grant(permission)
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
    private var inputTask: Task<Void, Never>?
    private var waitingForSelection = false { didSet { updateEscape() } }
    private var panelDismissible = false { didSet { updateEscape() } }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // AppKit's tooltip delay in milliseconds, for atst only. The icon-only
        // header buttons need their names sooner than the system default.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 500])
        LoginItem.turnOnForNewInstall()
        NSApp.setActivationPolicy(.accessory)
        hotKeyMonitor.onEscape = { [weak self] in
            guard let self, !self.panelController.closeIfVisible(), self.waitingForSelection else { return }
            self.cancelInput()
        }
        panelController.onDismissibleChange = { [weak self] dismissible in
            self?.panelDismissible = dismissible
        }
        settingsStore.$recordingShortcut
            .sink { [weak self] recording in self?.hotKeyMonitor.setSuspended(recording) }
            .store(in: &cancellables)
        var previous: AppConfiguration?
        settingsStore.$configuration
            .sink { [weak self] configuration in
                self?.apply(configuration, replacing: previous)
                previous = configuration
            }
            .store(in: &cancellables)
        _ = statusBarController
        updateChecker.canRelaunch = { [weak self] in self?.canRelaunch() ?? false }
        updateChecker.startAutomaticChecks()
        PermissionGuide.shared.canRelaunch = { [weak self] in self?.canRelaunch() ?? false }
        PermissionGuide.shared.resume { [weak self] in self?.translateSelection() }
    }

    private func canRelaunch() -> Bool {
        if let task = inputTask, !task.isCancelled { return false }
        return !panelController.hasUnfinishedWork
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
        }
        if previous?.cacheEnabled != configuration.cacheEnabled || previous?.cacheTTLDays != configuration.cacheTTLDays ||
            previous?.cacheMaxEntries != configuration.cacheMaxEntries {
            applyCacheSettings(configuration)
        }
        if configuration.aiEnabled && (previous?.aiEnabled != true || previous?.baseURL != configuration.baseURL) {
            OpenAICompatibleClient.prewarm(configuration: configuration)
        }
        if configuration.screenshotUseVisionOCR && previous?.screenshotUseVisionOCR != true {
            VisionOCRService.prewarm()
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
                    self.panelController.show(anchor: .mouse)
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
            self.panelController.show(anchor: selection.anchorRect.map { .rect($0) } ?? .mouse)
        }
    }

    private func translateScreenshot() {
        panelController.close()
        statusBarController.close()
        startInput(waitingForSelection: false) { [weak self] in
            guard let self else { return }
            guard PermissionChecker.isScreenRecordingTrusted else { throw AppError.screenRecordingPermissionRequired }
            let capture = try await self.screenshotProvider.captureInteractiveScreenshot()
            try Task.checkCancellation()
            let anchor = capture.recognisedRect.map(FloatingPanelAnchor.rect) ?? .point(capture.anchorPoint)
            let config = self.settingsStore.configuration
            guard config.screenshotUseVisionOCR else {
                self.viewModel.requestImageTranslation(capture)
                self.panelController.show(anchor: anchor)
                return
            }

            self.viewModel.beginScreenshotOCR()
            self.panelController.show(anchor: anchor)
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

    private func updateEscape() {
        hotKeyMonitor.setEscapeEnabled(panelDismissible || waitingForSelection)
    }

    /// After Accessibility is granted, the selection the user wanted
    /// translated is still there in the app they come back to.
    private func grant(_ permission: Permission) {
        PermissionGuide.shared.open(permission) { [weak self] in
            self?.translateSelection()
        }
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
