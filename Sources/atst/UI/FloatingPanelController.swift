import AppKit
import Combine
import SwiftUI

@MainActor
final class FloatingPanelController: NSObject, NSPopoverDelegate {
    private let viewModel: TranslatorViewModel
    private let onRetake: () -> Void
    private let onDismiss: () -> Void
    private let onOpenSettings: () -> Void
    private let onGrantPermission: (Permission) -> Void
    /// Whether Esc has something to close: the popover, or a window that
    /// closes like one.
    var onDismissibleChange: (Bool) -> Void = { _ in }
    /// Set when `show` is called and cleared when `close` is, so Esc works
    /// through the open animation and stops at the start of the close.
    private var isPresented = false
    private let onSubmitInput: (String) -> Void

    private let tooltipLayout = TooltipLayout()

    private lazy var hostingController: NSHostingController<TranslationResultView> = makeHostingController()
    private lazy var popover: NSPopover = makePopover()
    private lazy var anchorWindow: AnchorWindow = AnchorWindow()
    private var configObserver: AnyCancellable?
    private var stateObserver: AnyCancellable?
    private var spaceChangeObserver: NSObjectProtocol?
    private var outsideClickGlobalMonitor: Any?
    private var outsideClickLocalMonitor: Any?
    private var lastAppliedContentSize: NSSize?

    private var pinnedWindows: [PinnedWindowController] = []
    private var pendingPin: PinnedWindowController?

    var hasUnfinishedWork: Bool {
        viewModel.state.hasUnfinishedWork || pinnedWindows.contains(where: \.hasUnfinishedWork)
    }

    init(
        viewModel: TranslatorViewModel,
        onOpenSettings: @escaping () -> Void = {},
        onSubmitInput: @escaping (String) -> Void = { _ in },
        onRetake: @escaping () -> Void = {},
        onDismiss: @escaping () -> Void = {},
        onGrantPermission: @escaping (Permission) -> Void = { _ in }
    ) {
        self.viewModel = viewModel
        self.onRetake = onRetake
        self.onDismiss = onDismiss
        self.onGrantPermission = onGrantPermission
        self.onOpenSettings = onOpenSettings
        self.onSubmitInput = onSubmitInput
        super.init()
        spaceChangeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.close()
            }
        }
        configObserver = viewModel.$configuration
            .map(\.pinnedNoteFollowsAcrossSpaces)
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.pinnedWindows.forEach { $0.setFollowsAcrossSpaces(enabled) }
            }
        stateObserver = viewModel.$state
            .sink { [weak self] state in
                guard let self else { return }
                if state.takesTyping { self.takeKeyStatus() } else { self.relinquishKeyStatus() }
            }
    }

    deinit {
        if let spaceChangeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceChangeObserver)
        }
    }

    private var popoverWindow: NSWindow? { hostingController.view.window }

    func show(anchor: FloatingPanelAnchor = .mouse) {
        tooltipLayout.isAnimated = false
        let mouse = NSEvent.mouseLocation
        let visible = PopoverPlacement.visibleFrame(around: PopoverPlacement.screenPoint(for: anchor, mouse: mouse))
        let rect = PopoverPlacement.anchorRect(for: anchor, mouse: mouse, visible: visible)
        let side = PopoverPlacement.side(anchor: rect, visible: visible)
        tooltipLayout.maxContentHeight = side.maxContentHeight
        ensureSized()

        if popover.isShown {
            popover.animates = false
            popover.close()
        }
        closeUnpinnedWindows()
        anchorWindow.setFrame(rect, display: false)
        anchorWindow.orderFrontRegardless()
        popover.animates = true
        popover.show(relativeTo: anchorWindow.anchorView.bounds, of: anchorWindow.anchorView, preferredEdge: side.edge)
        configurePopoverWindow()
        startDismissalMonitors()
        isPresented = true
        reportDismissible()
    }

    func close() {
        isPresented = false
        stopDismissalMonitors()
        tooltipLayout.isAnimated = false
        if popover.isShown {
            popover.animates = true
            popover.close()
        } else {
            anchorWindow.orderOut(nil)
        }
        viewModel.cancelTranslation()
        onDismiss()
        reportDismissible()
    }

    /// Esc handler fed by the global hot key. The popover is shown without
    /// becoming key, so a local key monitor would never see Esc. An unpinned
    /// window goes the same way as a popover.
    @discardableResult
    func closeIfVisible() -> Bool {
        if popover.isShown {
            close()
            return true
        }
        return closeUnpinnedWindows()
    }

    @discardableResult
    private func closeUnpinnedWindows() -> Bool {
        let unpinned = pinnedWindows.filter { !$0.isPinned }
        unpinned.forEach { $0.close() }
        return !unpinned.isEmpty
    }

    func showInput(anchor: FloatingPanelAnchor, text: String = "", fromSettings: Bool = false) {
        viewModel.showInput(text: text, fromSettings: fromSettings)
        show(anchor: anchor)
        takeKeyStatus()
    }

    private func goBack() {
        guard viewModel.backDestination == .settings else { return viewModel.goBack() }
        close()
        onOpenSettings()
    }

    /// Only the forms take key status. The popover window is a nonactivating
    /// panel, so the user's app stays frontmost while the editor types.
    private func takeKeyStatus() {
        guard popover.isShown, let window = popoverWindow, !window.isKeyWindow else { return }
        window.makeKey()
    }

    private func relinquishKeyStatus() {
        guard popover.isShown, popoverWindow?.isKeyWindow == true else { return }
        NSApp.deactivate()
    }

    /// The popover window is created by AppKit, so these settings can only be
    /// applied once it exists. Clicks must not take the keyboard from the
    /// user's app, hover hints must work while atst is in the background, and
    /// the popover has to appear over fullscreen apps.
    private func configurePopoverWindow() {
        guard let window = popoverWindow else { return }
        window.allowsToolTipsWhenApplicationIsInactive = true
        window.collectionBehavior.insert(.fullScreenAuxiliary)
        (window as? NSPanel)?.becomesKeyOnlyIfNeeded = true
    }

    // MARK: - NSPopoverDelegate

    func popoverDidShow(_ notification: Notification) {
        guard notification.object as? NSPopover === popover else { return }
        configurePopoverWindow()
        // AppKit resizes a popover in one jump. SwiftUI drives every frame of
        // a size change instead, so the popover follows without animating.
        popover.animates = false
        tooltipLayout.isAnimated = true
        if viewModel.state.takesTyping { takeKeyStatus() }
    }

    /// AppKit asks before closing on its own, for example on Esc while the
    /// editor has the keyboard. Route that through `close()` so the run is
    /// cancelled and the monitors stop like any other dismissal. A popover
    /// being dragged out closes as AppKit wants.
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        guard pendingPin == nil else { return true }
        DispatchQueue.main.async { [weak self] in self?.close() }
        return false
    }

    func popoverDidClose(_ notification: Notification) {
        if !popover.isShown {
            anchorWindow.orderOut(nil)
            isPresented = false
        }
        reportDismissible()
        guard let pinned = pendingPin else { return }
        pendingPin = nil
        let reason = notification.userInfo?[NSPopover.closeReasonUserInfoKey] as? String
        guard reason == NSPopover.CloseReason.detachToWindow.rawValue else { return pinned.discard() }
        pinned.setPinned(false)
        keep(pinned)
        _ = viewModel.takePinnedRun()
        stopDismissalMonitors()
        tooltipLayout.isAnimated = false
        onDismiss()
    }

    // MARK: - Pinning

    func popoverShouldDetach(_ popover: NSPopover) -> Bool {
        viewModel.pinnableRun != nil
    }

    /// AppKit moves a dragged-out popover onto this window, which shows the
    /// same page without the arrow. It stays unpinned until its pin is clicked.
    func detachableWindow(for popover: NSPopover) -> NSWindow? {
        if let pendingPin { return pendingPin.window }
        guard let frame = popoverContentFrame, let pinned = makePinnedWindow() else { return nil }
        pinned.place(at: frame)
        pendingPin = pinned
        return pinned.window
    }

    /// The window is shown before the popover closes, so the popover fades
    /// out over it instead of leaving a gap.
    private func pin() {
        guard popover.isShown, let frame = popoverContentFrame, let pinned = makePinnedWindow() else { return }
        pinned.place(at: frame)
        keep(pinned)
        _ = viewModel.takePinnedRun()
        close()
    }

    private var popoverContentFrame: NSRect? {
        guard let window = popoverWindow else { return nil }
        let content = hostingController.view
        return window.convertToScreen(content.convert(content.bounds, to: nil))
    }

    private func makePinnedWindow() -> PinnedWindowController? {
        guard let pinnedModel = viewModel.makePinned() else { return nil }
        return PinnedWindowController(
            viewModel: pinnedModel,
            onOpenSettings: { [weak self] in self?.onOpenSettings() },
            onRetake: { [weak self] in self?.onRetake() }
        )
    }

    private func keep(_ pinned: PinnedWindowController) {
        pinned.onClose = { [weak self, weak pinned] in
            self?.pinnedWindows.removeAll { $0 === pinned }
            self?.reportDismissible()
        }
        pinned.onPinnedChange = { [weak self] in self?.reportDismissible() }
        pinned.show()
        pinnedWindows.append(pinned)
        reportDismissible()
    }

    private func reportDismissible() {
        onDismissibleChange(isPresented || pinnedWindows.contains { !$0.isPinned })
    }

    private func startDismissalMonitors() {
        stopDismissalMonitors()
        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            guard let window = event.window, window !== self.popoverWindow, window.parent !== self.popoverWindow else { return event }
            if self.pinnedWindows.contains(where: { $0.owns(event.window) }) { return event }
            self.close()
            return event
        }
    }

    private func stopDismissalMonitors() {
        [outsideClickGlobalMonitor, outsideClickLocalMonitor].forEach {
            if let m = $0 { NSEvent.removeMonitor(m) }
        }
        outsideClickGlobalMonitor = nil
        outsideClickLocalMonitor = nil
    }

    // MARK: - Sizing

    private func ensureSized() {
        hostingController.view.layoutSubtreeIfNeeded()
        let fitting = hostingController.view.fittingSize
        guard fitting.width > 1, fitting.height > 1 else { return }
        resizePopover(to: fitting)
    }

    private func resizePopover(to newSize: NSSize) {
        guard newSize.width > 1, newSize.height > 1 else { return }
        if let last = lastAppliedContentSize,
           abs(last.width - newSize.width) < 0.25,
           abs(last.height - newSize.height) < 0.25 {
            return
        }
        lastAppliedContentSize = newSize
        popover.contentSize = newSize
    }

    private func makeHostingController() -> NSHostingController<TranslationResultView> {
        let view = TranslationResultView(
            viewModel: viewModel,
            layout: tooltipLayout,
            onClose: { [weak self] in self?.close() },
            onContentSizeChange: { [weak self] size in
                self?.resizePopover(to: NSSize(width: size.width, height: size.height))
            },
            onPin: { [weak self] in self?.pin() },
            onRetake: { [weak self] in self?.onRetake() },
            onOpenSettings: { [weak self] in
                self?.close()
                self?.onOpenSettings()
            },
            onGrantPermission: { [weak self] permission in
                self?.close()
                self?.onGrantPermission(permission)
            },
            onSubmitInput: { [weak self] text in
                self?.onSubmitInput(text)
            },
            onBack: { [weak self] in self?.goBack() }
        )
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = []
        return controller
    }

    private func makePopover() -> NSPopover {
        let popover = NSPopover()
        popover.contentViewController = hostingController
        popover.behavior = .applicationDefined
        popover.delegate = self
        return popover
    }
}

enum FloatingPanelAnchor {
    case mouse
    case point(NSPoint)
    case rect(NSRect)
}

/// Where the popover's arrow points and how tall its content may grow.
enum PopoverPlacement {
    /// The pointer usually rests on the line it selected, so a point becomes
    /// one line of text tall and the popover opens below that line.
    static let lineHeight: CGFloat = 18

    /// The selection can sit on another screen than the pointer, for example
    /// when it was made with the keyboard.
    static func screenPoint(for anchor: FloatingPanelAnchor, mouse: NSPoint) -> NSPoint {
        switch anchor {
        case .mouse: return mouse
        case .point(let point): return point
        case .rect(let rect): return NSPoint(x: rect.midX, y: rect.midY)
        }
    }

    static func visibleFrame(around point: NSPoint) -> NSRect {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    static func anchorRect(for anchor: FloatingPanelAnchor, mouse: NSPoint, visible: NSRect) -> NSRect {
        switch anchor {
        case .mouse:
            return line(at: mouse)
        case .point(let point):
            return line(at: point)
        case .rect(let rect):
            // AppKit lays a popover over the middle of an anchor it can't sit
            // beside, which hides a large screenshot region.
            if rect.height > visible.height * 0.4 || rect.width > visible.width * 0.8 { return line(at: mouse) }
            return NSRect(x: rect.minX, y: rect.minY, width: max(rect.width, 1), height: max(rect.height, 1))
        }
    }

    /// Below the text has room for most results at this height.
    static let comfortableHeight: CGFloat = 360

    /// The side is chosen once per query. AppKit moves a popover to the other
    /// side whenever its content stops fitting, so loading, result and editor
    /// would jump between sides; the content is capped to the room on the
    /// chosen side, less the arrow and a margin, and scrolls instead.
    static func side(anchor: NSRect, visible: NSRect) -> (edge: NSRectEdge, maxContentHeight: CGFloat) {
        let below = anchor.minY - visible.minY
        let above = visible.maxY - anchor.maxY
        let opensBelow = below >= comfortableHeight || below >= above
        return (opensBelow ? .minY : .maxY, max(120, (opensBelow ? below : above) - 32))
    }

    private static func line(at point: NSPoint) -> NSRect {
        NSRect(x: point.x, y: point.y - lineHeight / 2, width: 1, height: lineHeight)
    }
}

/// An invisible window under the selection. A popover must hang off a view in
/// a visible window, and this one never takes clicks or the keyboard.
private final class AnchorWindow: NSPanel {
    let anchorView = NSView()

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = .popUpMenu
        collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        isReleasedWhenClosed = false
        anchorView.autoresizingMask = [.width, .height]
        contentView = anchorView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// A pinned window follows its content size top-left anchored. It takes key
/// status only while its editor or glossary form needs typing.
private final class PinnedPanel: NSPanel {
    var allowsKeyStatus = false

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "\(Branding.appName) pinned"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        allowsToolTipsWhenApplicationIsInactive = true
        level = .floating
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { allowsKeyStatus }

    override func setContentSize(_ newSize: NSSize) {
        let newFrame = NSRect(x: frame.minX, y: frame.maxY - newSize.height, width: newSize.width, height: newSize.height)
        guard newFrame != frame else { return }
        setFrame(newFrame, display: true, animate: false)
        invalidateShadow()
    }
}

// MARK: - Pinned window

@MainActor
private final class PinnedWindowController {
    private let viewModel: TranslatorViewModel
    private let panel = PinnedPanel()
    private let layout = TooltipLayout()
    private let windowState = PinnedWindowState()
    private var stateObserver: AnyCancellable?
    private var moveObserver: NSObjectProtocol?
    private var outsideClickGlobalMonitor: Any?
    private var outsideClickLocalMonitor: Any?

    var onClose: (() -> Void)?
    var onPinnedChange: (() -> Void)?
    var window: NSWindow { panel }
    var hasUnfinishedWork: Bool { viewModel.state.hasUnfinishedWork }
    var isPinned: Bool { windowState.isPinned }

    init(viewModel: TranslatorViewModel, onOpenSettings: @escaping () -> Void, onRetake: @escaping () -> Void) {
        self.viewModel = viewModel
        panel.collectionBehavior = Self.collectionBehavior(followsAcrossSpaces: viewModel.configuration.pinnedNoteFollowsAcrossSpaces)
        let view = TranslationResultView(
            viewModel: viewModel,
            layout: layout,
            window: windowState,
            onClose: { [weak self] in self?.close() },
            onContentSizeChange: { [weak panel] size in
                guard size.width > 1, size.height > 1 else { return }
                panel?.setContentSize(size)
            },
            onPin: { [weak self] in self.map { $0.setPinned(!$0.isPinned) } },
            onRetake: onRetake,
            onOpenSettings: onOpenSettings,
            onSubmitInput: { [weak viewModel] text in viewModel?.submitInput(text) },
            onBack: { [weak viewModel] in viewModel?.goBack() }
        )
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        panel.contentViewController = host
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.updateMaxHeight() }
        }
        stateObserver = viewModel.$state
            .map(\.takesTyping)
            .removeDuplicates()
            .sink { [weak self] typing in self?.setTyping(typing) }
    }

    deinit {
        if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
        [outsideClickGlobalMonitor, outsideClickLocalMonitor].compactMap { $0 }.forEach(NSEvent.removeMonitor)
    }

    func owns(_ other: NSWindow?) -> Bool { other === panel }

    func place(at frame: NSRect) {
        panel.setFrame(frame, display: false)
        updateMaxHeight()
    }

    func show() {
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in self?.layout.isAnimated = true }
    }

    /// A drag that was called off: the run still belongs to the popover.
    func discard() {
        panel.orderOut(nil)
    }

    func close() {
        stopOutsideClickMonitors()
        viewModel.cancelTranslation()
        panel.orderOut(nil)
        onClose?()
    }

    /// Unpinned, the window closes on a click elsewhere, like the popover.
    func setPinned(_ pinned: Bool) {
        guard windowState.isPinned != pinned else { return }
        windowState.isPinned = pinned
        defer { onPinnedChange?() }
        if pinned { return stopOutsideClickMonitors() }
        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, event.window !== self.panel else { return event }
            self.close()
            return event
        }
    }

    private func stopOutsideClickMonitors() {
        [outsideClickGlobalMonitor, outsideClickLocalMonitor].compactMap { $0 }.forEach(NSEvent.removeMonitor)
        outsideClickGlobalMonitor = nil
        outsideClickLocalMonitor = nil
    }

    func setFollowsAcrossSpaces(_ enabled: Bool) {
        panel.collectionBehavior = Self.collectionBehavior(followsAcrossSpaces: enabled)
    }

    private func setTyping(_ typing: Bool) {
        panel.allowsKeyStatus = typing
        if typing {
            panel.makeKey()
        } else if panel.isKeyWindow {
            NSApp.deactivate()
        }
    }

    private func updateMaxHeight() {
        let bottom = panel.screen?.visibleFrame.minY ?? 0
        let height = max(160, panel.frame.maxY - bottom - 8)
        if layout.maxContentHeight != height { layout.maxContentHeight = height }
    }

    /// `.fullScreenAuxiliary` keeps the window over a fullscreen app.
    /// `.canJoinAllSpaces`, when the user opts in, makes it follow across
    /// desktops; `.stationary` skips the slide during Mission Control.
    private static func collectionBehavior(followsAcrossSpaces: Bool) -> NSWindow.CollectionBehavior {
        followsAcrossSpaces ? [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary] : [.fullScreenAuxiliary]
    }
}
