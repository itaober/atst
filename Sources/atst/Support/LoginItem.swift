import Foundation
import ServiceManagement

/// Launch at login lives in System Settings' Login Items, where the user can
/// also change it, so atst reads it from there instead of keeping a copy that
/// would fight the user's choice. A new install turns it on once, since the
/// shortcuts only work while atst runs. Only a bundled app can register.
enum LoginItem {
    enum State { case off, on, needsApproval }

    static let offeredKey = "atst.loginItemOffered"
    /// Written on first launch by v0.6.0 through v0.9.1.
    static let earlierLaunchKey = "atst.accessibilityPromptedVersion"

    static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        default: .off
        }
    }

    static func set(_ on: Bool) {
        guard on != (state != .off) else { return }
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            AppLogger.log("launch at login \(on ? "registered" : "unregistered") status=\(SMAppService.mainApp.status.rawValue)")
        } catch {
            AppLogger.log("Could not update login item")
        }
    }

    /// Waits until atst runs from where it's installed: a copy opened from
    /// the disk image or a translocated one would register a path that goes
    /// away. An earlier version having run means atst isn't new, and
    /// whatever it chose then stays.
    static func turnOnForNewInstall(
        defaults: UserDefaults = .standard,
        bundlePath: String = Bundle.main.bundlePath,
        turnOn: () -> Void = { set(true) }
    ) {
        guard !defaults.bool(forKey: offeredKey),
              !bundlePath.hasPrefix("/Volumes/"), !bundlePath.contains("/AppTranslocation/")
        else { return }
        defaults.set(true, forKey: offeredKey)
        let launchedBefore = defaults.object(forKey: AppConfiguration.storageKey) != nil
            || defaults.object(forKey: earlierLaunchKey) != nil
        if !launchedBefore { turnOn() }
    }
}
