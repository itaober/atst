import AppKit
import ApplicationServices
import Carbon

@MainActor
final class SelectedTextProvider {
    private var pendingCopy: Task<String?, Never>?

    func selectedText() async throws -> SelectedText {
        try Task.checkCancellation()
        guard !IsSecureEventInputEnabled(), let app = NSWorkspace.shared.frontmostApplication else {
            throw AppError.noSelectedText
        }
        if let selection = try readSelectedTextViaAccessibility() {
            return selection
        }

        var interrupted = false
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            if event.type != .keyDown || (event.modifierFlags.contains(.command)
                && event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid())) {
                interrupted = true
            }
        }
        guard let monitor else { throw AppError.noSelectedText }
        defer { NSEvent.removeMonitor(monitor) }
        let text = try await copySelection(
            on: .general,
            isCurrent: { !interrupted && app.isActive && !IsSecureEventInputEnabled() },
            postCopy: postCopyShortcut
        )
        guard let text else { throw AppError.noSelectedText }
        return SelectedText(text: text, anchorRect: nil)
    }

    private func readSelectedTextViaAccessibility() throws -> SelectedText? {
        var focused: CFTypeRef?
        let system = AXUIElementCreateSystemWide()
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &value) == .success,
           value as? String == kAXSecureTextFieldSubrole {
            throw AppError.noSelectedText
        }
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success,
           let raw = value as? String, let text = normalized(raw) {
            return SelectedText(text: text, anchorRect: selectionBounds(in: element, text: raw))
        }

        // Some editors copy the entire current line when the selection is empty.
        var range = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        if range.length == 0 {
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
               let name = role as? String, name == kAXTextAreaRole || name == kAXTextFieldRole {
                throw AppError.noSelectedText
            }
            return nil
        }
        guard range.location >= 0, range.length > 0 else { return nil }
        var string: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, value, &string) == .success,
              let raw = string as? String, let text = normalized(raw) else { return nil }
        return SelectedText(text: text, anchorRect: selectionBounds(in: element, text: raw, range: range))
    }

    /// Where the selection is on screen, so the popover can point at it.
    /// Many apps, Chromium and Electron ones among them, don't report it.
    private func selectionBounds(in element: AXUIElement, text: String, range known: CFRange? = nil) -> NSRect? {
        guard let range = known ?? selectedRange(of: element) else { return nil }
        let trimmed = String(text.reversed().drop(while: \.isWhitespace).reversed())
        let length = range.length - (text.utf16.count - trimmed.utf16.count)
        guard range.location >= 0, length > 0 else { return nil }
        return SelectionAnchor.rect(
            whole: bounds(of: CFRange(location: range.location, length: length), in: element),
            last: bounds(of: CFRange(location: range.location + length - 1, length: 1), in: element),
            mainScreenHeight: NSScreen.screens.first?.frame.maxY ?? 0,
            screens: NSScreen.screens.map(\.frame)
        )
    }

    private func selectedRange(of element: AXUIElement) -> CFRange? {
        var value: CFTypeRef?
        var range = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    private func bounds(of range: CFRange, in element: AXUIElement) -> CGRect? {
        var range = range
        var result: CFTypeRef?
        var rect = CGRect.zero
        guard let parameter = AXValueCreate(.cfRange, &range),
              AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &result) == .success,
              let result, CFGetTypeID(result) == AXValueGetTypeID(),
              AXValueGetValue(result as! AXValue, .cgRect, &rect) else { return nil }
        return rect
    }

    func copySelection(
        on board: NSPasteboard,
        isCurrent: @escaping () -> Bool,
        postCopy: () -> Bool
    ) async throws -> String? {
        while let pendingCopy {
            _ = await pendingCopy.value
            try Task.checkCancellation()
        }
        try Task.checkCancellation()
        let initial = board.changeCount
        guard isCurrent(), let saved = snapshot(board),
              board.changeCount == initial, isCurrent(), postCopy() else { return nil }

        // A posted ⌘C can still arrive after cancellation. Finish restoring it
        // before a second request snapshots the pasteboard.
        let operation = Task { @MainActor () -> String? in
            defer { self.pendingCopy = nil }
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard isCurrent() else { return nil }
                let changed = board.changeCount
                if changed == initial { continue }
                guard changed == initial + 1 else { return nil }
                guard let items = board.pasteboardItems, !items.isEmpty else { continue }
                guard !items.contains(where: Self.shouldSkip) else { return nil }
                let text = self.normalized(board.string(forType: .string))
                guard board.changeCount == changed, isCurrent() else { return nil }
                board.clearContents()
                if !saved.isEmpty, !board.writeObjects(saved) {
                    AppLogger.log("Could not restore pasteboard")
                }
                return text
            }
            return nil
        }
        pendingCopy = operation
        let value = await operation.value
        try Task.checkCancellation()
        return value
    }

    private static func shouldSkip(_ item: NSPasteboardItem) -> Bool {
        item.types.contains { type in
            switch type.rawValue {
            case "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                 "com.apple.pasteboard.promised-file-url", "com.apple.NSFilePromiseItemMetaData":
                return true
            default:
                return false
            }
        }
    }

    private func snapshot(_ board: NSPasteboard) -> [NSPasteboardItem]? {
        guard let items = board.pasteboardItems, !items.contains(where: Self.shouldSkip) else { return nil }
        var bytesRemaining = 32 * 1024 * 1024
        var saved: [NSPasteboardItem] = []
        for item in items {
            guard !item.types.isEmpty else { return nil }
            let copy = NSPasteboardItem()
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= bytesRemaining,
                      copy.setData(data, forType: type) else { return nil }
                bytesRemaining -= data.count
            }
            saved.append(copy)
        }
        return saved
    }

    private func postCopyShortcut() -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = .maskCommand
            event.post(tap: .cghidEventTap)
        }
        return true
    }

    private func normalized(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

struct SelectedText {
    var text: String
    var anchorRect: NSRect?
}

enum SelectionAnchor {
    /// Accessibility measures from the top-left of the main screen; AppKit
    /// from its bottom-left. A one-line selection is pointed at in the middle.
    /// Across lines the popover would sit below the whole block, so it points
    /// at the end of the selection, where a drag usually stops.
    static func rect(whole: CGRect?, last: CGRect?, mainScreenHeight: CGFloat, screens: [CGRect]) -> NSRect? {
        func usable(_ rect: CGRect?) -> CGRect? {
            guard let rect, rect.height > 0, rect.height < 2000, rect.width >= 0, rect.width < 10000 else { return nil }
            return rect
        }
        let chosen: CGRect
        switch (usable(whole), usable(last)) {
        case let (whole?, last?): chosen = whole.height > last.height * 1.5 ? last : whole
        case let (whole?, nil): chosen = whole
        case let (nil, last?): chosen = last
        case (nil, nil): return nil
        }
        let rect = NSRect(x: chosen.minX, y: mainScreenHeight - chosen.maxY, width: max(chosen.width, 1), height: chosen.height)
        return screens.contains { $0.intersects(rect) } ? rect : nil
    }
}
