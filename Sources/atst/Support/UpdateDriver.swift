import Combine
import Foundation
import Sparkle

@MainActor
final class UpdateDriver: NSObject, ObservableObject, SPUUserDriver, SPUUpdaterDelegate {
    private enum Phase {
        case idle, requested, relaunching, awaitingQuitRetry
        case ready(() -> Void)
    }

    private enum Failure {
        case busy, location, verification, install

        init(_ error: Error) {
            var cause = error as NSError
            for _ in 0..<4 {
                guard cause.domain == SUSparkleErrorDomain, let code = Int32(exactly: cause.code) else { break }
                switch SUError(rawValue: code) {
                case .runningFromDiskImageError, .runningTranslocated:
                    self = .location
                    return
                case .appcastParseError, .signatureError, .validationError:
                    self = .verification
                    return
                default:
                    break
                }
                guard let nested = cause.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
                cause = nested
            }
            self = .install
        }

        var message: String {
            switch self {
            case .busy: return L.pick("Finish translating or editing first.", "请先结束翻译或编辑，再点更新。")
            case .location: return L.pick("Reopen \(Branding.appName) from Applications.", "请将 \(Branding.appName) 拖到「应用程序」后重新打开。")
            case .verification: return L.pick("Update could not be verified.", "更新验证失败，请稍后重试。")
            case .install: return L.pick("Update failed. Try again.", "更新失败，请再点「更新」。")
            }
        }
    }

    @Published private var phase: Phase = .idle
    @Published private var failure: Failure?
    @Published private(set) var availableVersion: String?
    @Published private(set) var progress: Double?

    var canRelaunch: () -> Bool = { true }
    private var retryTermination: (() -> Void)?
    @Published private var manualCheckFeedback: UpdateChecker.ManualCheckState = .idle
    private var probeInProgress = false
    private var expectedBytes: Double = 0
    private var receivedBytes: Double = 0

    var manualCheckState: UpdateChecker.ManualCheckState {
        guard case .idle = phase else { return .unavailable }
        return manualCheckFeedback
    }

    func probe(using updater: SPUUpdater, manually: Bool) {
        guard case .idle = phase else { return }
        if manually {
            manualCheckFeedback = .checking
        }
        guard !probeInProgress else { return }
        guard !updater.sessionInProgress else {
            if manually { manualCheckFeedback = .failed }
            return
        }
        probeInProgress = true
        updater.checkForUpdateInformation()
    }

    func clearManualCheckFeedback() {
        manualCheckFeedback = .idle
    }

    var failureMessage: String? {
        availableVersion != nil || failure == .location ? failure?.message : nil
    }
    var isUpdating: Bool {
        switch phase {
        case .requested, .relaunching, .awaitingQuitRetry: return true
        default: return false
        }
    }
    var isRelaunching: Bool {
        if case .relaunching = phase { return true }
        return false
    }

    func install(start: () -> Void) {
        guard availableVersion != nil, !isUpdating else { return }
        guard canRelaunch() else {
            failure = .busy
            return
        }
        clearManualCheckFeedback()
        switch phase {
        case .idle:
            failure = nil
            phase = .requested
            start()
        case .ready(let resume):
            failure = nil
            phase = .relaunching
            resume()
        case .requested, .relaunching, .awaitingQuitRetry:
            break
        }
    }

    func relaunchWasCancelled() {
        guard isRelaunching else { return }
        phase = retryTermination.map(Phase.ready) ?? .awaitingQuitRetry
        failure = .busy
    }

    static func installableVersion(_ displayVersion: String, signature: SPUAppcastSigningValidationStatus,
                                   fileURL: URL?, informationOnly: Bool) -> String? {
        let version = displayVersion.hasPrefix("v") ? String(displayVersion.dropFirst()) : displayVersion
        guard signature == .succeeded, !informationOnly, fileURL?.scheme == "https", fileURL?.host != nil,
              (1...64).contains(version.utf8.count),
              version.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) }
              }) else { return nil }
        return version
    }

    private func installableVersion(_ item: SUAppcastItem) -> String? {
        Self.installableVersion(item.displayVersionString, signature: item.signingValidationStatus,
                                fileURL: item.fileURL, informationOnly: item.isInformationOnlyUpdate)
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        if probeInProgress || !isUpdating {
            let version = installableVersion(item)
            if availableVersion != version { failure = nil }
            availableVersion = version
        }
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        availableVersion = nil
        failure = nil
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        if updateCheck == .updateInformation {
            probeInProgress = false
            let manual = manualCheckState == .checking
            if let error, Failure(error) == .location {
                availableVersion = nil
                failure = .location
            }
            if manual {
                if Self.isCurrentVersion(error) {
                    manualCheckFeedback = .upToDate
                } else {
                    manualCheckFeedback = error == nil && availableVersion != nil ? .idle : .failed
                }
            }
            // Sparkle has released the probe. Honor an explicit installation click made while it was running.
            if case .requested = phase {
                if error == nil, availableVersion != nil {
                    updater.checkForUpdates()
                } else {
                    if let error, availableVersion != nil { failure = Failure(error) }
                    phase = .idle
                }
            }
        } else {
            if let error, isUpdating, availableVersion != nil, failure == nil {
                failure = Failure(error)
            }
            dismissUpdateInstallation()
        }
    }

    private static func isCurrentVersion(_ error: Error?) -> Bool {
        guard let error = error as NSError?,
              error.domain == SUSparkleErrorDomain, error.code == SUError.noUpdateError.rawValue,
              error.userInfo[SPULatestAppcastItemFoundKey] is SUAppcastItem,
              let reason = error.userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber else { return false }
        let value = SPUNoUpdateFoundReason(rawValue: reason.int32Value)
        return value == .onLatestVersion || value == .onNewerThanLatestVersion
    }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate updateItem: SUAppcastItem) -> Bool { false }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        guard isUpdating, failure == nil else { return false }
        guard canRelaunch() else {
            failure = .busy
            return false
        }
        phase = .relaunching
        progress = nil
        return true
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        respondToOffer(version: installableVersion(appcastItem), userInitiated: state.userInitiated,
                       alreadyInstalling: state.stage == .installing, reply: reply)
    }

    func respondToOffer(version: String?, userInitiated: Bool, alreadyInstalling: Bool = false,
                        reply: (SPUUserUpdateChoice) -> Void) {
        guard let version else {
            if isUpdating { failure = .verification }
            reply(alreadyInstalling ? .skip : .dismiss)
            return
        }
        availableVersion = version
        guard userInitiated, failure == nil, case .requested = phase else {
            reply(.dismiss)
            return
        }
        guard canRelaunch() else {
            failure = .busy
            reply(.dismiss)
            return
        }
        reply(.install)
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        availableVersion = nil
        failure = nil
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        if isUpdating { failure = Failure(error) }
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        receivedBytes = 0
        expectedBytes = 0
        progress = nil
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        expectedBytes = Double(expectedContentLength)
        updateDownloadProgress()
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        receivedBytes += Double(length)
        updateDownloadProgress()
    }

    private func updateDownloadProgress() {
        progress = expectedBytes > 0 ? min(1, receivedBytes / expectedBytes) : nil
    }

    func showDownloadDidStartExtractingUpdate() { progress = nil }

    func showExtractionReceivedProgress(_ progress: Double) {
        self.progress = progress.isFinite ? min(1, max(0, progress)) : nil
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        progress = nil
        guard failure == nil, case .requested = phase else {
            // Dismissing a prepared update would still allow Sparkle to install it on ordinary quit.
            reply(.skip)
            return
        }
        if canRelaunch() {
            phase = .relaunching
            reply(.install)
        } else {
            failure = .busy
            phase = .ready { reply(.install) }
        }
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        retryTermination = applicationTerminated ? nil : retryTerminatingApplication
        if case .awaitingQuitRetry = phase, let retryTermination {
            phase = .ready(retryTermination)
        }
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        availableVersion = nil
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        phase = .idle
        progress = nil
        retryTermination = nil
    }
}
