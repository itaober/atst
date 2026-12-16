import Foundation

/// Single source of truth for the app's brand strings. Lets us swap
/// the visible name in one place if we ever rename, and keeps the
/// dozens of stringly-typed references in code consistent.
enum Branding {
    static let appName = "atst"
    static let bundleIdentifier = "dev.local.atst"

    static let githubRepoPath = "itaober/atst"

    static var versionDisplay: String {
        releaseVersion.map { "v" + $0 } ?? "dev"
    }

    /// Returns the semver portion only ("0.1.3"), or nil for dev builds.
    static var releaseVersion: String? {
        guard let raw = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              !raw.isEmpty,
              raw != "dev",
              raw.first?.isNumber == true else {
            return nil
        }
        return raw
    }

    /// Release page URL for the current version (or the latest releases
    /// list when this is a dev build).
    static var currentReleaseURL: URL {
        if let v = releaseVersion {
            return URL(string: "https://github.com/\(githubRepoPath)/releases/tag/v\(v)")!
        }
        return URL(string: "https://github.com/\(githubRepoPath)/releases")!
    }
}
