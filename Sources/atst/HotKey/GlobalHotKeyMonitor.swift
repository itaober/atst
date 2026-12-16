import AppKit
import ApplicationServices
import Carbon
import CoreGraphics

final class GlobalHotKeyMonitor {
    struct Binding {
        let keyCode: UInt32
        let modifiers: UInt32
        let action: () -> Void
    }

    private(set) var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var bindings: [Binding] = []
    /// Called on a bare Esc keyDown (no modifiers); return true to swallow
    /// it. The tooltip never becomes key — atst stays inactive after ⌥D so
    /// the user's app keeps focus — so this tap is the only place that
    /// sees the keystroke.
    var onEscape: (() -> Bool)?
    var isRecordingShortcut: () -> Bool = { false }
    private var isStarted = false

    func update(bindings: [Binding]) {
        self.bindings = bindings
    }

    @discardableResult
    func start() -> Bool {
        if isStarted, eventTap != nil {
            return true
        }
        stop()

        guard PermissionChecker.isAccessibilityTrusted else {
            return false
        }

        let mask = 1 << CGEventType.keyDown.rawValue
        let selfPointer = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: globalHotKeyTapCallback,
            userInfo: selfPointer
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        self.isStarted = true
        return true
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        isStarted = false
    }

    func reenableIfNeeded() {
        guard let tap = eventTap else {
            return
        }
        if !CGEvent.tapIsEnabled(tap: tap) {
            AppLogger.log("CGEventTap was disabled, re-enabling")
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            AppLogger.log("CGEventTap disabled by system type=\(type.rawValue), re-enabling")
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown,
              event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else {
            return Unmanaged.passUnretained(event)
        }

        let handled = handleKeyDown(
            keyCode: UInt32(event.getIntegerValueField(.keyboardEventKeycode)),
            modifiers: Self.carbonModifiers(from: event.flags),
            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        )
        return handled ? nil : Unmanaged.passUnretained(event)
    }

    func handleKeyDown(keyCode: UInt32, modifiers: UInt32, isRepeat: Bool) -> Bool {
        guard !isRecordingShortcut() else { return false }
        if keyCode == UInt32(kVK_Escape), modifiers == 0 {
            return onEscape?() ?? false
        }
        guard let binding = bindings.first(where: { $0.keyCode == keyCode && $0.modifiers == modifiers }) else {
            return false
        }
        if !isRepeat {
            DispatchQueue.main.async { binding.action() }
        }
        return true
    }

    static func carbonModifiers(from flags: CGEventFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.maskCommand) {
            modifiers |= UInt32(cmdKey)
        }
        if flags.contains(.maskAlternate) {
            modifiers |= UInt32(optionKey)
        }
        if flags.contains(.maskControl) {
            modifiers |= UInt32(controlKey)
        }
        if flags.contains(.maskShift) {
            modifiers |= UInt32(shiftKey)
        }
        return modifiers
    }
}

private func globalHotKeyTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let monitor = Unmanaged<GlobalHotKeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()
    return monitor.handle(type: type, event: event)
}
