import AppKit
import Combine
import QuartzCore
import SwiftUI

@MainActor
final class FloatingPanelController {
    private let viewModel: TranslatorViewModel
    private let onRetake: () -> Void
    private let onDismiss: () -> Void
    private let onOpenSettings: () -> Void
    private let onSubmitInput: (String) -> Void

    /// Drives the tooltip's max-height constraint so the panel can never
    /// overflow the active screen, and a drag to a position with more
    /// room automatically dismisses the scroll bar.
    private let tooltipLayout = TooltipLayout()

    private lazy var hostingController: NSHostingController<TranslationResultView> = makeHostingController()
    private lazy var panel: TooltipPanel = makePanel()
    private var configObserver: AnyCancellable?
    private var stateObserver: AnyCancellable?
    private var spaceChangeObserver: NSObjectProtocol?
    private var outsideClickGlobalMonitor: Any?
    private var outsideClickLocalMonitor: Any?
    private var panelMoveObserver: NSObjectProtocol?
    private var lastAppliedContentSize: NSSize?

    private var noteControllers: [PinnedNoteController] = []

    var hasUnfinishedWork: Bool {
        viewModel.state.hasUnfinishedWork || noteControllers.contains(where: \.hasUnfinishedWork)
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
            }
        // Key status is only wanted while a form is up; hand it back the
        // moment the state moves on so the result renders as a normal tooltip.
        stateObserver = viewModel.$state
            .sink { [weak self] state in
                guard let self else { return }
                if state.takesTyping {
                    self.panel.allowsKeyStatus = true
                    if self.panel.isVisible { self.panel.makeKeyAndOrderFront(nil) }
                } else {
                    self.relinquishKeyStatus()
                }
            }
    }

    deinit {
        if let spaceChangeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceChangeObserver)
        }
    }

    func show(anchor: FloatingPanelAnchor = .mouse, activate: Bool = true) {
        // Placement needs the final size, so the panel jumps to it first and
        // only glides between sizes once it is on screen.
        tooltipLayout.isAnimated = false
        ensureSized()

        let topLeft = topLeftPoint(for: anchor, size: panel.frame.size)

        if !panel.isVisible {
            panel.alphaValue = 0
        }
        panel.setFrameTopLeftPoint(topLeft)
        // First cap of the session — happens before the alpha-in animation
        // so the very first render is already bounded.
        updateMaxContentHeight()

        if activate {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate()
        } else {
            panel.orderFrontRegardless()
        }

        if panel.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }

        startDismissalMonitors()
        startPanelMoveObserver()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.tooltipLayout.isAnimated = true
        }
    }

    func close() {
        stopDismissalMonitors()
        stopPanelMoveObserver()
        tooltipLayout.isAnimated = false
        panel.allowsKeyStatus = false
        panel.orderOut(nil)
        viewModel.cancelTranslation()
        onDismiss()
    }

    /// Esc handler fed by the global hotkey tap. After ⌥D the panel is
    /// shown without becoming key, so a local key monitor would never see Esc.
    @discardableResult
    func closeIfVisible() -> Bool {
        guard panel.isVisible else { return false }
        close()
        return true
    }

    /// Manual-entry mode. The panel becomes key so the editor takes
    /// keystrokes, but the app is not activated — a nonactivating panel
    /// receives keys while the user's app stays frontmost, and skipping
    /// activation avoids the focus-switch flash.
    func showInput(anchor: FloatingPanelAnchor, text: String = "", fromSettings: Bool = false) {
        viewModel.showInput(text: text, fromSettings: fromSettings)
        panel.allowsKeyStatus = true
        show(anchor: anchor, activate: false)
        panel.makeKeyAndOrderFront(nil)
    }

    private func goBack() {
        guard viewModel.backDestination == .settings else { return viewModel.goBack() }
        close()
        onOpenSettings()
    }

    /// A key window renders Liquid Glass in its clear "active" form, so the
    /// read-only tooltip must not be key. Re-ordering is the sanctioned way
    /// for a nonactivating panel to give key status back.
    private func relinquishKeyStatus() {
        guard panel.allowsKeyStatus else { return }
        panel.allowsKeyStatus = false
        if panel.isKeyWindow, panel.isVisible {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    // MARK: - Pin handling

    private func detachAsNote() {
        guard panel.isVisible, let run = viewModel.takePinnedRun() else { return }
        let originTopLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        let note = PinnedNoteController(run: run, configuration: viewModel.configuration)
        note.onUserClose = { [weak self, weak note] in
            guard let self, let note else { return }
            self.noteControllers.removeAll { $0 === note }
        }
        noteControllers.append(note)
        note.show(at: originTopLeft)

        close()
    }

    private func startDismissalMonitors() {
        stopDismissalMonitors()
        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            guard let window = event.window, window !== self.panel, window.parent !== self.panel else { return event }
            if self.noteControllers.contains(where: { $0.owns(event.window) }) { return event }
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

    // MARK: - Panel move observer (drag → recompute max content height)

    private func startPanelMoveObserver() {
        stopPanelMoveObserver()
        // `NSWindow.didMoveNotification` fires after AppKit finishes
        // dragging via `performDrag(with:)`. Recompute the max content
        // height so the ScrollView in the SwiftUI tree can drop the
        // scroll bar if the new position gives enough room — or show it
        // if the user dragged the panel down into less room.
        panelMoveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.updateMaxContentHeight() }
        }
    }

    private func stopPanelMoveObserver() {
        if let panelMoveObserver {
            NotificationCenter.default.removeObserver(panelMoveObserver)
            self.panelMoveObserver = nil
        }
    }

    // MARK: - Sizing

    private func ensureSized() {
        hostingController.view.layoutSubtreeIfNeeded()
        let fitting = hostingController.view.fittingSize
        guard fitting.width > 1, fitting.height > 1 else { return }
        resizePanel(to: fitting)
    }

    private func handleContentSizeChange(_ size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        resizePanel(to: NSSize(width: size.width, height: size.height))
    }

    private func resizePanel(to newSize: NSSize) {
        guard newSize.width > 1, newSize.height > 1 else { return }
        if let last = lastAppliedContentSize,
           abs(last.width - newSize.width) < 0.25,
           abs(last.height - newSize.height) < 0.25 {
            return
        }
        lastAppliedContentSize = newSize
        panel.setContentSize(newSize)
        // setContentSize is top-anchored (see TooltipPanel), so the new
        // bottom edge may have moved — keep the available-height cap
        // in sync with the new frame.
        updateMaxContentHeight()
    }

    private func makeHostingController() -> NSHostingController<TranslationResultView> {
        let view = TranslationResultView(
            viewModel: viewModel,
            layout: tooltipLayout,
            onClose: { [weak self] in self?.close() },
            onContentSizeChange: { [weak self] size in
                self?.handleContentSizeChange(size)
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
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor
        return controller
    }

    /// Recompute the maximum content height based on the panel's current
    /// top edge and the active screen's visible frame. Pushed into the
    /// SwiftUI tree via `tooltipLayout`; the ScrollView inside the view
    /// re-evaluates and shows/hides the scroll bar as needed.
    ///
    /// Called from three places:
    ///   1. After `show()` positions the panel (initial cap).
    ///   2. After `resizePanel(...)` adjusts content size (keep cap in sync
    ///      with new top edge, since `TooltipPanel.setContentSize` is
    ///      top-anchored).
    ///   3. On `NSWindow.didMoveNotification` (user dragged the panel).
    private func updateMaxContentHeight() {
        let topY = panel.frame.maxY
        let probe = NSPoint(x: panel.frame.midX, y: topY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(probe) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        // 8pt safety margin to the bottom of the visible area — same as
        // smart positioning uses. Floor at 120pt so the tooltip never
        // becomes uselessly short on tiny screens / edge cases.
        let available = max(120, topY - visible.minY - 8)
        if tooltipLayout.maxContentHeight != available {
            tooltipLayout.maxContentHeight = available
        }
    }

    private func makePanel() -> TooltipPanel {
        let panel = TooltipPanel(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = Branding.appName
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        // atst stays in the background while the tooltip is up, and AppKit
        // hides hover hints in background apps by default.
        panel.allowsToolTipsWhenApplicationIsInactive = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.contentViewController = hostingController
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
        panel.isReleasedWhenClosed = false
        // Movable + nonactivating: the user can drag the panel via the
        // header strip (see `WindowDragHandle`) without stealing app focus
        // from whatever they were translating from. `isMovableByWindowBackground`
        // stays off so dragging the translation body doesn't kidnap text
        // selection.
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        return panel
    }

    /// Smart placement: convert the anchor to a rect, then try candidate
    /// positions (right → below → above → left) and pick the first one
    /// that fully fits the screen's visible area. Falls back to the
    /// largest-area-clamped position when none fully fit (e.g. a huge
    /// tooltip on a small external display).
    ///
    /// This replaces the previous "just offset from the anchor point and
    /// clamp" logic, which often pushed the tooltip away from the source
    /// when the source was near the screen edge.
    private func topLeftPoint(for anchor: FloatingPanelAnchor, size: NSSize) -> NSPoint {
        let anchorRect = self.anchorRect(for: anchor)
        let probe = NSPoint(x: anchorRect.midX, y: anchorRect.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(probe) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let candidates = candidatePositions(anchor: anchorRect, size: size)
        for candidate in candidates where fitsInside(topLeft: candidate, size: size, frame: visible) {
            return candidate
        }
        // Nothing fits cleanly — pick whichever candidate maximises on-screen
        // area and clamp it to keep at least an edge visible.
        let best = candidates.max(by: { onScreenArea(topLeft: $0, size: size, frame: visible) < onScreenArea(topLeft: $1, size: size, frame: visible) }) ?? candidates[0]
        return clamp(topLeft: best, size: size, frame: visible)
    }

    private func anchorRect(for anchor: FloatingPanelAnchor) -> NSRect {
        switch anchor {
        case .mouse:
            let p = NSEvent.mouseLocation
            return NSRect(x: p.x, y: p.y, width: 1, height: 1)
        case .point(let p):
            return NSRect(x: p.x, y: p.y, width: 1, height: 1)
        case .rect(let r):
            return r
        }
    }

    private func candidatePositions(anchor: NSRect, size: NSSize) -> [NSPoint] {
        let gap: CGFloat = 8
        // Position the panel's top-left such that the panel sits on each side
        // of the anchor with `gap` spacing. macOS y axis points up, so:
        //   - top-of-panel = topLeft.y
        //   - bottom-of-panel = topLeft.y - size.height
        return [
            // Right of anchor, aligned to anchor's top edge
            NSPoint(x: anchor.maxX + gap, y: anchor.maxY),
            // Below anchor, aligned to anchor's left edge
            NSPoint(x: anchor.minX,       y: anchor.minY - gap),
            // Above anchor, aligned to anchor's left edge
            NSPoint(x: anchor.minX,       y: anchor.maxY + size.height + gap),
            // Left of anchor, aligned to anchor's top edge
            NSPoint(x: anchor.minX - size.width - gap, y: anchor.maxY)
        ]
    }

    private func fitsInside(topLeft: NSPoint, size: NSSize, frame: NSRect) -> Bool {
        let panelRect = NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        return frame.contains(panelRect)
    }

    private func onScreenArea(topLeft: NSPoint, size: NSSize, frame: NSRect) -> CGFloat {
        let panelRect = NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        let overlap = frame.intersection(panelRect)
        return overlap.isEmpty ? 0 : overlap.width * overlap.height
    }

    private func clamp(topLeft: NSPoint, size: NSSize, frame: NSRect) -> NSPoint {
        let minX = frame.minX + 8
        let maxX = frame.maxX - size.width - 8
        let minTop = frame.minY + size.height + 8
        let maxTop = frame.maxY - 8
        let x = min(max(topLeft.x, minX), max(minX, maxX))
        let y = min(max(topLeft.y, minTop), max(minTop, maxTop))
        return NSPoint(x: x, y: y)
    }
}

enum FloatingPanelAnchor {
    case mouse
    case point(NSPoint)
    case rect(NSRect)
}

/// The expand / collapse animation is owned entirely by SwiftUI. AppKit just
/// follows instantly with a top-left anchor — no AppKit animation clock to
/// fight against. Result: one driver, smooth drawer feel.
private final class TooltipPanel: NSPanel {
    /// Key status is granted only while the manual-input editor needs to
    /// type. Everywhere else the panel stays non-key: a key window renders
    /// Liquid Glass in its clear "active" form, and clicking the header to
    /// drag would otherwise flip the tooltip into that look.
    var allowsKeyStatus = false
    override var canBecomeKey: Bool { allowsKeyStatus }

    override func setContentSize(_ newSize: NSSize) {
        let currentFrame = frame
        let topLeftY = currentFrame.maxY
        let newFrame = NSRect(
            x: currentFrame.minX,
            y: topLeftY - newSize.height,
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

        let panel = TooltipPanel(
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

    func owns(_ window: NSWindow?) -> Bool { window === panel }

    func show(at topLeft: NSPoint) {
        hostingController.view.layoutSubtreeIfNeeded()
        let fitting = hostingController.view.fittingSize
        let size = (fitting.width > 1 && fitting.height > 1) ? fitting : panel.frame.size
        let frame = NSRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        panel.setFrame(frame, display: true)
        updateHeight()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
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
    private static func collectionBehavior(followsAcrossSpaces: Bool) -> NSWindow.CollectionBehavior {
        if followsAcrossSpaces {
            return [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        }
        return [.fullScreenAuxiliary]
    }
}
