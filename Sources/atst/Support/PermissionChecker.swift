import ApplicationServices
import CoreGraphics
import Foundation

/// atst depends on two TCC permissions, each gating one feature:
///
///   1. **Accessibility** — selection translation. Reading the selection and
///      the `⌘C` fallback in `SelectedTextProvider` need it. From macOS 27.3
///      it is System & App Protection Override, and a grant limited to chosen
///      apps still passes `AXIsProcessTrusted` but can't post `⌘C`.
///   2. **Screen Recording** — screenshot translation through
///      `screencapture -i`. A grant takes effect after atst restarts.
///
/// Neither is requested up front: the shortcut that needs one explains it
/// and hands over to `PermissionGuide`.
enum PermissionChecker {
    static let usesProtectionOverride = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
    )

    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted() && (!usesProtectionOverride || CGPreflightPostEventAccess())
    }

    static var isScreenRecordingTrusted: Bool {
        CGPreflightScreenCaptureAccess()
    }
}
