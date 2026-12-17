import AppKit
import Carbon

/// Global shortcuts through the system hot key service, which needs no
/// permission, so a shortcut pressed before Accessibility is granted can
/// still explain what it needs. Esc is registered only while something it
/// closes is up; the rest of the time it reaches the user's app.
final class GlobalHotKeyMonitor {
    struct Binding {
        let keyCode: UInt32
        let modifiers: UInt32
        let action: () -> Void
    }

    var onEscape: () -> Void = {}

    private static let signature: OSType = 0x6174_7374
    private static let escapeID = UInt32.max
    private var bindings: [Binding] = []
    private var bindingKeys: [EventHotKeyRef] = []
    private var escapeKey: EventHotKeyRef?
    private var wantsEscape = false
    private var isSuspended = false
    private var handler: EventHandlerRef?

    init() {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr, id.signature == GlobalHotKeyMonitor.signature else { return OSStatus(eventNotHandledErr) }
            let monitor = Unmanaged<GlobalHotKeyMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { monitor.fire(id.id) }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    deinit {
        stop()
        if let handler { RemoveEventHandler(handler) }
    }

    func update(bindings: [Binding]) {
        self.bindings = bindings
        refreshBindings()
    }

    func setEscapeEnabled(_ enabled: Bool) {
        wantsEscape = enabled
        refreshEscape()
    }

    /// Releases every shortcut while the recorder in Settings listens for one.
    func setSuspended(_ suspended: Bool) {
        guard isSuspended != suspended else { return }
        isSuspended = suspended
        refreshBindings()
        refreshEscape()
    }

    func stop() {
        setSuspended(true)
    }

    private func refreshBindings() {
        bindingKeys.forEach { UnregisterEventHotKey($0) }
        bindingKeys = isSuspended ? [] : bindings.enumerated().compactMap { index, binding in
            register(keyCode: binding.keyCode, modifiers: binding.modifiers, id: UInt32(index))
        }
    }

    private func refreshEscape() {
        let escape = wantsEscape && !isSuspended
        if escape, escapeKey == nil {
            escapeKey = register(keyCode: UInt32(kVK_Escape), modifiers: 0, id: Self.escapeID)
        } else if !escape, let key = escapeKey {
            UnregisterEventHotKey(key)
            escapeKey = nil
        }
    }

    private func register(keyCode: UInt32, modifiers: UInt32, id: UInt32) -> EventHotKeyRef? {
        var key: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode, modifiers, EventHotKeyID(signature: Self.signature, id: id),
            GetEventDispatcherTarget(), 0, &key
        )
        if status != noErr { AppLogger.note("hot key \(keyCode)/\(modifiers) not registered: \(status)") }
        return key
    }

    private func fire(_ id: UInt32) {
        if id == Self.escapeID { return onEscape() }
        guard !isSuspended, bindings.indices.contains(Int(id)) else { return }
        bindings[Int(id)].action()
    }
}
