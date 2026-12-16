import Combine
import Foundation
import Sparkle

@MainActor
final class UpdateChecker: ObservableObject {
    private let driver = UpdateDriver()
    private var updater: SPUUpdater?

    nonisolated var objectWillChange: ObservableObjectPublisher { driver.objectWillChange }
    var availableVersion: String? { driver.availableVersion }
    var hasUpdate: Bool { availableVersion != nil }
    var isUpdating: Bool { driver.isUpdating }
    var isRelaunching: Bool { driver.isRelaunching }
    var progress: Double? { driver.progress }
    var failureMessage: String? { driver.failureMessage }

    var canRelaunch: () -> Bool {
        get { driver.canRelaunch }
        set { driver.canRelaunch = newValue }
    }

    func checkInBackground() {
        if updater == nil {
            let bundle = Bundle.main
            guard Branding.releaseVersion != nil,
                  let rawURL = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
                  let url = URL(string: rawURL), url.scheme == "https", url.host != nil,
                  bundle.object(forInfoDictionaryKey: "SUPublicEDKey") != nil,
                  bundle.object(forInfoDictionaryKey: "SURequireSignedFeed") as? Bool == true,
                  bundle.object(forInfoDictionaryKey: "SURequireFeedBundleIdentifier") as? Bool == true,
                  bundle.object(forInfoDictionaryKey: "SUAllowsPackageUpdates") as? Bool == false,
                  bundle.object(forInfoDictionaryKey: "SUVerifyUpdateBeforeExtraction") as? Bool == true,
                  bundle.object(forInfoDictionaryKey: "SUAllowsAutomaticUpdates") as? Bool == false else { return }

            let candidate = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: driver)
            do {
                try candidate.start()
                updater = candidate
            } catch {
                return
            }
        }
        guard let updater, !updater.sessionInProgress, driver.shouldProbe else { return }
        updater.checkForUpdateInformation()
    }

    func install() {
        guard let updater else { return }
        driver.install {
            if !updater.sessionInProgress {
                updater.checkForUpdates()
            }
        }
    }

    func relaunchWasCancelled() {
        driver.relaunchWasCancelled()
    }
}
