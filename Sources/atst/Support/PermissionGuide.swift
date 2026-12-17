import AppKit
import PermissionFlow

enum Permission {
    case accessibility, screenRecording

    /// The name System Settings shows. Accessibility was renamed in macOS 27
    /// and 27.3, and Screen Recording in macOS 15.
    var name: String {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        switch self {
        case .accessibility where PermissionChecker.usesProtectionOverride:
            return L.pick("System & App Protection Override", "系统与 App 保护覆盖")
        case .accessibility:
            return major >= 27
                ? L.pick("Device Control and Data Access", "设备控制和数据访问")
                : L.pick("Accessibility", "辅助功能")
        case .screenRecording:
            return major >= 15
                ? L.pick("Screen & System Audio Recording", "录屏与系统录音")
                : L.pick("Screen Recording", "屏幕录制")
        }
    }

    var isGranted: Bool {
        switch self {
        case .accessibility: PermissionChecker.isAccessibilityTrusted
        case .screenRecording: PermissionChecker.isScreenRecordingTrusted
        }
    }

    /// From macOS 27.3 the list can't take a dragged app: the user adds atst
    /// with + after it has asked, which no longer shows a prompt.
    fileprivate var takesDraggedApp: Bool {
        self == .screenRecording || !PermissionChecker.usesProtectionOverride
    }

    fileprivate var settingsURL: URL {
        takesDraggedApp ? pane.settingsURL : URL(string: "x-apple.systempreferences:com.apple.preference.security")!
    }

    fileprivate var pane: PermissionFlowPane {
        switch self {
        case .accessibility: .accessibility
        case .screenRecording: .screenRecording
        }
    }
}

/// Opens the privacy page in System Settings with a panel beside it: one the
/// user drags atst from into the list, or, where that no longer works, the
/// steps to add it.
@MainActor
final class PermissionGuide {
    static let shared = PermissionGuide()

    private static let settingsID = "com.apple.systempreferences"
    private static let returnKey = "returnAfterGrant"
    private static let returnWindow: TimeInterval = 120
    private static let watchLimit: TimeInterval = 600
    private let flow = PermissionFlowController()
    private let steps = PermissionStepsPanel()
    private var watch: Timer?
    var canRelaunch: () -> Bool = { true }

    /// With `onGranted`, granting Accessibility within two minutes brings back
    /// the app that was in front and then runs it, so its selection can be
    /// read. Screen Recording only takes effect after atst restarts, which
    /// System Settings offers itself. The panels close with System Settings.
    ///
    /// From macOS 27.3 a running process keeps the event-posting answer it
    /// read before the grant, and the grant can change in place, so atst
    /// relaunches once the user leaves System Settings with Accessibility on
    /// but posting still refused. https://github.com/saurabhav88/EnviousWispr/issues/5279
    func open(_ permission: Permission, onGranted: (() -> Void)? = nil) {
        watch?.invalidate()
        closePanels()
        guard !permission.isGranted else {
            NSWorkspace.shared.open(permission.settingsURL)
            return
        }
        let origin = onGranted == nil ? nil : NSWorkspace.shared.frontmostApplication
        let showsSteps = !permission.takesDraggedApp
        if showsSteps {
            let listed = AXIsProcessTrusted()
            Self.ask()
            steps.show(title: L.pick("Let atst read selected text", "让 atst 读取选中的文字"), steps: Self.overrideSteps(readding: listed))
            NSWorkspace.shared.open(permission.settingsURL)
        } else {
            flow.setLocaleIdentifier(L.isChinese ? "zh-Hans" : "en")
            flow.authorize(pane: permission.pane, suggestedAppURLs: [Bundle.main.bundleURL])
        }
        guard permission == .accessibility else { return }
        let started = Date()
        var settingsSeen = false
        watch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let target = origin.flatMap { !$0.isTerminated && -started.timeIntervalSinceNow < Self.returnWindow ? $0 : nil }
                if PermissionChecker.isAccessibilityTrusted {
                    timer.invalidate()
                    self.closePanels()
                    if let target, let onGranted { self.returnTo(target, then: onGranted) }
                    return
                }
                let settingsOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsID).isEmpty
                let front = NSWorkspace.shared.frontmostApplication
                settingsSeen = settingsSeen || front?.bundleIdentifier == Self.settingsID
                let left = settingsSeen && (!settingsOpen || (front?.bundleIdentifier != Self.settingsID && front?.activationPolicy == .regular))
                if left, AXIsProcessTrusted() {
                    guard self.canRelaunch() else { return }
                    timer.invalidate()
                    self.closePanels()
                    Self.relaunch(returningTo: target)
                    return
                }
                if (settingsSeen && !settingsOpen) || -started.timeIntervalSinceNow > Self.watchLimit {
                    timer.invalidate()
                    self.closePanels()
                    return
                }
                if showsSteps { self.steps.follow(Self.settingsWindow()) }
            }
        }
    }

    /// Picks up where `open` left off when it relaunched atst.
    func resume(then action: @escaping () -> Void) {
        let defaults = UserDefaults.standard
        guard let record = defaults.dictionary(forKey: Self.returnKey) else { return }
        defaults.removeObject(forKey: Self.returnKey)
        guard let pid = record["pid"] as? Int, let until = record["until"] as? Date, until > Date(),
              let app = NSRunningApplication(processIdentifier: pid_t(pid)), !app.isTerminated
        else { return }
        returnTo(app, then: action)
    }

    private func returnTo(_ app: NSRunningApplication, then action: @escaping () -> Void) {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            Self.bringBack(app)
        }
        let asked = Date()
        watch = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { timer in
            MainActor.assumeIsolated {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                    timer.invalidate()
                    action()
                } else if asked.timeIntervalSinceNow < -2 {
                    timer.invalidate()
                }
            }
        }
    }

    private func closePanels() {
        flow.closePanel()
        steps.close()
    }

    /// The exact name of the whole-Mac choice isn't settled across Apple's
    /// own pages, so the steps describe it instead.
    private static func overrideSteps(readding: Bool) -> [String] {
        let list = Permission.accessibility.name
        return [
            L.pick("Click \(list).", "点「\(list)」。"),
            readding
                ? L.pick("Select atst and click −, then click + and add it again.", "选中 atst 点 −，再点 + 把它加回来。")
                : L.pick("Click + below the list and choose atst.", "点列表下方的 +，选 atst。"),
            L.pick("Choose the option for the whole Mac, not Choose Apps, then confirm and enter your password.",
                   "选对整台 Mac 生效的那项（不是「选取 App」），确认后输入密码。"),
        ]
    }

    /// No prompt appears from macOS 27.3, but asking puts atst under the
    /// list's recently requested apps.
    private static func ask() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(prompt)
    }

    /// The app to return to goes through defaults rather than the command
    /// line, so no other process can have atst copy from an app it names.
    private static func relaunch(returningTo app: NSRunningApplication?) {
        if let app {
            UserDefaults.standard.set(["pid": Int(app.processIdentifier), "until": Date().addingTimeInterval(15)], forKey: returnKey)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if let error {
                AppLogger.note("relaunch after grant failed: \((error as NSError).code)")
                return
            }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    /// System Settings' main window: its largest visible one, as sheets and
    /// helper windows sit at the same level. Window bounds of other apps need
    /// no permission.
    private static func settingsWindow() -> NSRect? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == settingsID,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primary = NSScreen.screens.first
        else { return nil }
        let frames = windows.compactMap { window -> CGRect? in
            guard window[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  window[kCGWindowLayer as String] as? Int == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width > 320, rect.height > 240
            else { return nil }
            return rect
        }
        guard let rect = frames.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
        return NSRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// A background app can't take focus for another app with `activate`
    /// since macOS 14; opening it through Launch Services can.
    private static func bringBack(_ app: NSRunningApplication) {
        guard let url = app.bundleURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
