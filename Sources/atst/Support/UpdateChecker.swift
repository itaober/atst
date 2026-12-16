import Combine
import Foundation
import Sparkle

@MainActor
final class UpdateChecker: ObservableObject {
    enum ManualCheckState {
        case unavailable, idle, checking, upToDate, failed
    }

    private let driver = UpdateDriver()
    private var updater: SPUUpdater? {
        willSet { objectWillChange.send() }
    }
    private let startUpdater: @MainActor (UpdateDriver) -> SPUUpdater?
    private let sleep: @MainActor (Duration) async throws -> Void
    private var automaticChecks: Task<Void, Never>?

    init(startUpdater: @escaping @MainActor (UpdateDriver) -> SPUUpdater? = UpdateChecker.startReleaseUpdater,
         sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0, clock: .continuous) }) {
        self.startUpdater = startUpdater
        self.sleep = sleep
    }

    deinit { automaticChecks?.cancel() }

    nonisolated var objectWillChange: ObservableObjectPublisher { driver.objectWillChange }
    var manualCheckState: ManualCheckState { updater == nil ? .unavailable : driver.manualCheckState }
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

    private static func startReleaseUpdater(driver: UpdateDriver) -> SPUUpdater? {
        let bundle = Bundle.main
        guard Branding.releaseVersion != nil,
              let rawURL = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let url = URL(string: rawURL), url.scheme == "https", url.host != nil,
              bundle.object(forInfoDictionaryKey: "SUPublicEDKey") != nil,
              bundle.object(forInfoDictionaryKey: "SURequireSignedFeed") as? Bool == true,
              bundle.object(forInfoDictionaryKey: "SURequireFeedBundleIdentifier") as? Bool == true,
              bundle.object(forInfoDictionaryKey: "SUAllowsPackageUpdates") as? Bool == false,
              bundle.object(forInfoDictionaryKey: "SUVerifyUpdateBeforeExtraction") as? Bool == true,
              bundle.object(forInfoDictionaryKey: "SUAllowsAutomaticUpdates") as? Bool == false else { return nil }

        let updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: driver)
        do {
            try updater.start()
            return updater
        } catch {
            return nil
        }
    }

    func startAutomaticChecks() {
        guard automaticChecks == nil, let updater = self.updater ?? startUpdater(driver) else { return }
        self.updater = updater
        driver.probe(using: updater, manually: false)
        automaticChecks = Task { [weak self, sleep] in
            while !Task.isCancelled {
                do { try await sleep(.seconds(60 * 60)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                self.driver.probe(using: updater, manually: false)
            }
        }
    }

    func stopAutomaticChecks() {
        automaticChecks?.cancel()
        automaticChecks = nil
    }

    func checkManually() {
        guard let updater else { return }
        driver.probe(using: updater, manually: true)
    }

    func clearManualCheckFeedback() {
        driver.clearManualCheckFeedback()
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
