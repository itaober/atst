import AppKit
import Combine
import QuartzCore
import SwiftUI

@MainActor
final class FloatingPanelController: NSObject, NSPopoverDelegate {
    private let viewModel: TranslatorViewModel
    private let onRetake: () -> Void
    private let onDismiss: () -> Void
    private let onOpenSettings: () -> Void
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

    private var noteControllers: [PinnedNoteController] = []
    private var pendingNote: PinnedNoteController?
    private var detachedPopovers: [DetachedPopover] = []

    var hasUnfinishedWork: Bool {
        viewModel.state.hasUnfinishedWork
            || noteControllers.contains(where: \.hasUnfinishedWork)
            || detachedPopovers.contains(where: \.hasUnfinishedWork)
    }

    init(
        viewModel: TranslatorViewModel,
        onOpenSettings: @escaping () -> Void = {},
        onSubmitInput: @escaping (String) -> Void = { _ in },
        onRetake: @escaping () -> Void = {},
        onDismiss: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.onRetake = onRetake
        self.onDismiss = onDismiss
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
        // Push the "follow across desktops" flag into every live pinned
        // note whenever the user flips it in settings. `removeDuplicates`
        // keeps us from re-applying on every unrelated config save (cache
        // toggle, target language, etc.).
        configObserver = viewModel.$configuration
            .map(\.pinnedNoteFollowsAcrossSpaces)
            .removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                for note in self.noteControllers {
                    note.setFollowsAcrossSpaces(enabled)
                }
                for detached in self.detachedPopovers {
                    detached.setFollowsAcrossSpaces(enabled)
                }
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
        let visible = PopoverPlacement.visibleFrame(around: mouse)
        let rect = PopoverPlacement.anchorRect(for: anchor, mouse: mouse, visible: visible)
        let side = PopoverPlacement.side(anchor: rect, visible: visible)
        tooltipLayout.maxContentHeight = side.maxContentHeight
        ensureSized()

        if popover.isShown {
            popover.animates = false
            popover.close()
        }
        anchorWindow.setFrame(rect, display: false)
        anchorWindow.orderFrontRegardless()
        popover.animates = true
        popover.show(relativeTo: anchorWindow.anchorView.bounds, of: anchorWindow.anchorView, preferredEdge: side.edge)
        configurePopoverWindow()
        startDismissalMonitors()
    }

    func close() {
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
    }

    /// Esc handler fed by the global hotkey tap. The popover is shown without
    /// becoming key, so a local key monitor would never see Esc.
    @discardableResult
    func closeIfVisible() -> Bool {
        guard popover.isShown else { return false }
        close()
        return true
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
    /// the popover has to appear over fullscreen apps like the panel it replaced.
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
    /// cancelled and the monitors stop like any other dismissal. Detached
    /// windows and a popover turning into a note close as AppKit wants.
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        guard popover === self.popover, pendingNote == nil else { return true }
        DispatchQueue.main.async { [weak self] in self?.close() }
        return false
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover else { return }
        guard closed === popover else { return detachedPopoverDidClose(closed) }
        if !popover.isShown { anchorWindow.orderOut(nil) }
        guard let note = pendingNote else { return }
        pendingNote = nil
        let reason = notification.userInfo?[NSPopover.closeReasonUserInfoKey] as? String
        if reason == NSPopover.CloseReason.detachToWindow.rawValue { return finishDetaching() }
        discard(note)
    }

    // MARK: - Detaching

    func popoverShouldDetach(_ popover: NSPopover) -> Bool {
        guard popover === self.popover, viewModel.pinnableRun != nil else { return false }
        hostingController.title = viewModel.state.sourceText
        return true
    }

    /// Trial only: an Option-drag keeps the system's own detached window so
    /// the two can be compared; a plain drag turns the popover into a note.
    func detachableWindow(for popover: NSPopover) -> NSWindow? {
        guard !NSEvent.modifierFlags.contains(.option) else { return nil }
        guard popover === self.popover, let run = viewModel.pinnableRun, let origin = noteOrigin else { return nil }
        let note = pendingNote ?? keep(PinnedNoteController(run: run, configuration: viewModel.configuration))
        pendingNote = note
        note.place(at: origin)
        AppLogger.note("Popover detaching to a pinned note")
        return note.window
    }

    /// The system window shows the popover's own content, which follows the
    /// next selection. It switches to the run before that can happen, and the
    /// next popover gets fresh instances.
    func popoverDidDetach(_ popover: NSPopover) {
        guard popover === self.popover, pendingNote == nil,
              let window = popoverWindow, let run = viewModel.pinnableRun else { return }
        detachedPopovers.append(DetachedPopover(
            popover: popover, window: window, anchor: anchorWindow, run: run, configuration: viewModel.configuration
        ))
        AppLogger.note("Popover detached to \(type(of: window)), panel \(window is NSPanel), can become key \(window.canBecomeKey)")
        _ = viewModel.takePinnedRun()
        stopDismissalMonitors()
        tooltipLayout.isAnimated = false
        hostingController = makeHostingController()
        self.popover = makePopover()
        anchorWindow = AnchorWindow()
        lastAppliedContentSize = nil
        onDismiss()
    }

    private func finishDetaching() {
        stopDismissalMonitors()
        tooltipLayout.isAnimated = false
        _ = viewModel.takePinnedRun()
        onDismiss()
    }

    private func detachedPopoverDidClose(_ closed: NSPopover) {
        guard let index = detachedPopovers.firstIndex(where: { $0.popover === closed }) else { return }
        detachedPopovers.remove(at: index).didClose()
    }

    // MARK: - Pin handling

    private func detachAsNote() {
        guard popover.isShown, let origin = noteOrigin, let run = viewModel.takePinnedRun() else { return }
        keep(PinnedNoteController(run: run, configuration: viewModel.configuration)).show(at: origin)
        close()
    }

    /// Where a note lines its rows up with the popover's, so pinning only
    /// swaps the frame around the result.
    private var noteOrigin: NSPoint? {
        guard let window = popoverWindow else { return nil }
        let content = hostingController.view
        let frame = window.convertToScreen(content.convert(content.bounds, to: nil))
        let inset = TranslationResultView.contentInset
        let offset = PinnedNoteView.contentOffset
        return NSPoint(x: frame.minX + inset - offset.width, y: frame.maxY - inset + offset.height)
    }

    @discardableResult
    private func keep(_ note: PinnedNoteController) -> PinnedNoteController {
        note.onUserClose = { [weak self, weak note] in
            guard let self, let note else { return }
            self.noteControllers.removeAll { $0 === note }
        }
        noteControllers.append(note)
        return note
    }

    private func discard(_ note: PinnedNoteController) {
        note.window.orderOut(nil)
        noteControllers.removeAll { $0 === note }
    }

    private func startDismissalMonitors() {
        stopDismissalMonitors()
        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            guard let window = event.window, window !== self.popoverWindow, window.parent !== self.popoverWindow else { return event }
            if self.noteControllers.contains(where: { $0.owns(event.window) }) { return event }
            if self.detachedPopovers.contains(where: { $0.owns(event.window) }) { return event }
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
            onPin: { [weak self] in self?.detachAsNote() },
            onRetake: { [weak self] in self?.onRetake() },
            onOpenSettings: { [weak self] in
                self?.close()
                self?.onOpenSettings()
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

/// Pinned notes follow their content size top-left anchored, and never take
/// key status: a key window renders Liquid Glass in its clear "active" form.
private final class NotePanel: NSPanel {
    override var canBecomeKey: Bool { false }

    override func setContentSize(_ newSize: NSSize) {
        let currentFrame = frame
        let newFrame = NSRect(
            x: currentFrame.minX,
            y: currentFrame.maxY - newSize.height,
            width: newSize.width,
            height: newSize.height
        )
        if newFrame == currentFrame { return }
        setFrame(newFrame, display: true, animate: false)
    }
}

// MARK: - Pinned note window

@MainActor
private final class PinnedNoteController {
    private let panel: NSPanel
    private let hostingController: NSHostingController<PinnedNoteView>

    var onUserClose: (() -> Void)?
    var hasUnfinishedWork: Bool { hostingController.rootView.run.state.hasUnfinishedWork }

    private let layout = TooltipLayout()
    private var moveObserver: NSObjectProtocol?

    init(run: TranslationRun, configuration: AppConfiguration) {
        var dismissAction: () -> Void = {}
        var sizeAction: (CGSize) -> Void = { _ in }
        let view = PinnedNoteView(
            run: run, layout: layout, configuration: configuration,
            onClose: { dismissAction() }, onSize: { sizeAction($0) }
        )
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = NSColor.clear.cgColor
        self.hostingController = host

        let panel = NotePanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 100),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "\(Branding.appName) note"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.level = .floating
        panel.collectionBehavior = Self.collectionBehavior(followsAcrossSpaces: configuration.pinnedNoteFollowsAcrossSpaces)
        panel.contentViewController = host
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
        panel.isReleasedWhenClosed = false
        panel.isMovable = true
        panel.isMovableByWindowBackground = true
        self.panel = panel
        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.updateHeight() }
        }
        sizeAction = { [weak panel] size in
            guard size.width > 1, size.height > 1 else { return }
            panel?.setContentSize(size)
        }
        dismissAction = { [weak self] in
            guard let self else { return }
            run.cancel()
            self.panel.orderOut(nil)
            self.onUserClose?()
        }
    }

    deinit {
        if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
    }

    private func updateHeight() {
        let bottom = panel.screen?.visibleFrame.minY ?? 0
        let height = max(125, panel.frame.maxY - bottom - 8)
        if layout.maxContentHeight != height { layout.maxContentHeight = height }
    }

    var window: NSWindow { panel }

    func owns(_ window: NSWindow?) -> Bool { window === panel }

    func place(at topLeft: NSPoint) {
        hostingController.view.layoutSubtreeIfNeeded()
        let fitting = hostingController.view.fittingSize
        let size = (fitting.width > 1 && fitting.height > 1) ? fitting : panel.frame.size
        let frame = NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
        updateHeight()
    }

    func show(at topLeft: NSPoint) {
        place(at: topLeft)
        panel.orderFrontRegardless()
    }

    /// Re-applies the Spaces-following collection behavior. Called when
    /// the user flips the toggle in settings so live notes update without
    /// needing to be re-pinned.
    func setFollowsAcrossSpaces(_ enabled: Bool) {
        panel.collectionBehavior = Self.collectionBehavior(followsAcrossSpaces: enabled)
    }

    /// `.fullScreenAuxiliary` keeps the note visible when another app is
    /// in fullscreen. `.canJoinAllSpaces` (only when the user opts in)
    /// makes it follow across desktops / Spaces; `.stationary` pairs with
    /// it to skip the parallax slide during Mission Control transitions.
    static func collectionBehavior(followsAcrossSpaces: Bool) -> NSWindow.CollectionBehavior {
        if followsAcrossSpaces {
            return [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        }
        return [.fullScreenAuxiliary]
    }
}

// MARK: - System detached window

/// A popover the user dragged into the system's detached window. It shows the
/// run the way a note does and cancels it when the window closes.
@MainActor
private final class DetachedPopover {
    let popover: NSPopover
    private let window: NSWindow
    private let anchor: NSWindow
    private let run: TranslationRun
    private let layout = TooltipLayout()

    var hasUnfinishedWork: Bool { run.state.hasUnfinishedWork }

    init(popover: NSPopover, window: NSWindow, anchor: NSWindow, run: TranslationRun, configuration: AppConfiguration) {
        self.popover = popover
        self.window = window
        self.anchor = anchor
        self.run = run
        let content = NSHostingController(rootView: PinnedNoteView(
            run: run, layout: layout, configuration: configuration, framed: false,
            onClose: {},
            onSize: { [weak popover] size in
                guard size.width > 1, size.height > 1 else { return }
                popover?.contentSize = size
            }
        ))
        content.sizingOptions = []
        content.title = run.state.sourceText
        layout.maxContentHeight = max(125, window.frame.maxY - (window.screen?.visibleFrame.minY ?? 0) - 40)
        popover.contentViewController = content
        window.hidesOnDeactivate = false
        window.allowsToolTipsWhenApplicationIsInactive = true
        window.level = .floating
        window.collectionBehavior = PinnedNoteController.collectionBehavior(
            followsAcrossSpaces: configuration.pinnedNoteFollowsAcrossSpaces
        )
        (window as? NSPanel)?.becomesKeyOnlyIfNeeded = true
    }

    func owns(_ other: NSWindow?) -> Bool { other === window }

    func setFollowsAcrossSpaces(_ enabled: Bool) {
        window.collectionBehavior = PinnedNoteController.collectionBehavior(followsAcrossSpaces: enabled)
    }

    func didClose() {
        run.cancel()
        anchor.orderOut(nil)
    }
}
