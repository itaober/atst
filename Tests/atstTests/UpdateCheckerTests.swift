import Sparkle
import XCTest
@testable import atst

final class UpdateCheckerTests: XCTestCase {
    @MainActor
    func testDevelopmentBuildDoesNotOfferAnUpdate() {
        let checker = UpdateChecker()
        checker.startAutomaticChecks()
        checker.checkManually()
        XCTAssertEqual(checker.manualCheckState, .unavailable)
        checker.install()
        XCTAssertFalse(checker.hasUpdate)
        XCTAssertFalse(checker.isUpdating)
        XCTAssertNil(checker.failureMessage)
    }

    @MainActor
    func testOnlyVerifiedInstallableReleasesAreOffered() {
        let archive = URL(string: "https://example.org/atst.zip")
        func version(_ value: String, _ signature: SPUAppcastSigningValidationStatus = .succeeded,
                     archiveURL: URL? = archive, infoOnly: Bool = false) -> String? {
            UpdateDriver.installableVersion(value, signature: signature, fileURL: archiveURL, informationOnly: infoOnly)
        }
        XCTAssertEqual(version("v1.2.3"), "1.2.3")
        XCTAssertNil(version("1.2", .failed))
        XCTAssertNil(version("1.2", .skipped))
        XCTAssertNil(version("1.2", archiveURL: nil))
        XCTAssertNil(version("1.2", archiveURL: URL(string: "http://example.org/atst.zip")))
        XCTAssertNil(version("1.2", infoOnly: true))
        for invalid in ["", "v", "1..2", "1.2.", "dev", "1.2\n"] {
            XCTAssertNil(version(invalid))
        }
    }

    @MainActor
    func testExplicitClickDownloadsOnceThenAutomaticallyRelaunches() {
        let driver = availableUpdate()
        driver.respondToOffer(version: "1.2", userInitiated: true) { XCTAssertEqual($0, .dismiss) }
        XCTAssertFalse(driver.isUpdating)
        driver.install {}
        driver.install { XCTFail("Duplicate download") }
        XCTAssertTrue(driver.isUpdating)
        assertProbeIsBlocked(driver)
        driver.respondToOffer(version: "1.2", userInitiated: true) { XCTAssertEqual($0, .install) }
        driver.showReady { XCTAssertEqual($0, .install) }
        XCTAssertTrue(driver.isRelaunching)
        driver.install { XCTFail("Second install during relaunch") }
    }

    @MainActor
    func testActiveEditingBlocksDownloadAndPausesPreparedUpdateUntilNextClick() {
        let driver = availableUpdate()
        driver.canRelaunch = { false }
        driver.install { XCTFail("Busy at click") }
        XCTAssertFalse(driver.isUpdating)
        XCTAssertNotNil(driver.failureMessage)

        driver.canRelaunch = { true }
        driver.install {}
        driver.canRelaunch = { false }
        var replies = [SPUUserUpdateChoice]()
        driver.showReady { replies.append($0) }
        XCTAssertTrue(replies.isEmpty)
        XCTAssertFalse(driver.isUpdating)
        assertProbeIsBlocked(driver)
        driver.install { XCTFail("Downloaded a second time") }
        XCTAssertTrue(replies.isEmpty)
        driver.canRelaunch = { true }
        driver.install { XCTFail("Downloaded a second time") }
        driver.install { XCTFail("Relaunched a second time") }
        XCTAssertEqual(replies, [.install])
        XCTAssertTrue(driver.isRelaunching)
        XCTAssertNil(driver.failureMessage)
    }

    @MainActor
    func testRefusedQuitRetriesExistingInstallationOnce() {
        let driver = availableUpdate()
        driver.install {}
        driver.showReady { XCTAssertEqual($0, .install) }
        var retries = 0
        driver.relaunchWasCancelled()
        driver.showInstallingUpdate(withApplicationTerminated: false) { retries += 1 }
        driver.canRelaunch = { false }
        driver.install { XCTFail("New download") }
        XCTAssertEqual(retries, 0)
        driver.canRelaunch = { true }
        driver.install { XCTFail("New download") }
        driver.install { XCTFail("Second quit request") }
        XCTAssertEqual(retries, 1)
        XCTAssertTrue(driver.isRelaunching)
    }

    @MainActor
    func testDownloadProgressHandlesUnknownAndIncorrectSizes() {
        let driver = availableUpdate()
        driver.install {}
        driver.showDownloadInitiated {}
        driver.showDownloadDidReceiveData(ofLength: 10)
        XCTAssertNil(driver.progress)
        driver.showDownloadDidReceiveExpectedContentLength(100)
        XCTAssertEqual(driver.progress, 0.1)
        driver.showDownloadDidReceiveExpectedContentLength(5)
        XCTAssertEqual(driver.progress, 1)
        driver.showDownloadDidReceiveExpectedContentLength(0)
        XCTAssertNil(driver.progress)
        driver.showDownloadDidStartExtractingUpdate()
        XCTAssertNil(driver.progress)
        driver.showExtractionReceivedProgress(0.3)
        XCTAssertEqual(driver.progress, 0.3)
        driver.showExtractionReceivedProgress(.nan)
        XCTAssertNil(driver.progress)
    }

    @MainActor
    func testWithdrawnUpdateRemovesRetryMessage() {
        let driver = availableUpdate()
        driver.canRelaunch = { false }
        driver.install { XCTFail("Unexpected installation") }
        XCTAssertNotNil(driver.failureMessage)
        driver.showUpdateNotFoundWithError(NSError(domain: SUSparkleErrorDomain, code: Int(SUError.noUpdateError.rawValue))) {}
        XCTAssertNil(driver.availableVersion)
        XCTAssertNil(driver.failureMessage)
    }

    @MainActor
    func testReadOnlyLocationExplainsWhyUpdatesAreUnavailable() {
        for code in [SUError.runningFromDiskImageError, .runningTranslocated] {
            let driver = UpdateDriver()
            let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: driver)
            driver.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: URLError(.notConnectedToInternet))
            XCTAssertNil(driver.failureMessage)
            driver.updater(updater, didFinishUpdateCycleFor: .updateInformation,
                           error: NSError(domain: SUSparkleErrorDomain, code: Int(code.rawValue)))
            XCTAssertNil(driver.availableVersion)
            XCTAssertNotNil(driver.failureMessage)
            XCTAssertEqual(driver.manualCheckState, .idle)
        }
    }

    @MainActor
    func testNestedSparkleVerificationFailureIsDifferentFromNetworkFailure() {
        func failureMessage(for error: Error) -> String? {
            let driver = availableUpdate()
            driver.install {}
            driver.showUpdaterError(error) {}
            driver.dismissUpdateInstallation()
            return driver.failureMessage
        }
        let verification = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.validationError.rawValue))
        let wrapped = (0..<2).reduce(verification) { underlying, _ in
            NSError(domain: SUSparkleErrorDomain, code: Int(SUError.installationError.rawValue),
                    userInfo: [NSUnderlyingErrorKey: underlying])
        }
        XCTAssertEqual(failureMessage(for: wrapped), failureMessage(for: verification))
        XCTAssertNotEqual(failureMessage(for: wrapped), failureMessage(for: URLError(.networkConnectionLost)))
    }

    @MainActor
    func testSignatureOrNetworkFailureDoesNotInstallAndCanRetry() {
        for error in [NSError(domain: SUSparkleErrorDomain, code: Int(SUError.signatureError.rawValue)),
                      NSError(domain: SUSparkleErrorDomain, code: Int(SUError.appcastParseError.rawValue)),
                      URLError(.networkConnectionLost) as NSError] {
            let driver = availableUpdate()
            driver.install {}
            driver.showUpdaterError(error) {}
            driver.showReady { XCTAssertEqual($0, .skip) }
            driver.dismissUpdateInstallation()
            XCTAssertNotNil(driver.failureMessage)
            XCTAssertEqual(driver.availableVersion, "1.2")
            XCTAssertFalse(driver.isUpdating)
            var checks = 0
            driver.install { checks += 1 }
            XCTAssertEqual(checks, 1)
            XCTAssertNil(driver.failureMessage)
            driver.respondToOffer(version: nil, userInitiated: true) { XCTAssertEqual($0, .dismiss) }
            driver.respondToOffer(version: nil, userInitiated: true, alreadyInstalling: true) { XCTAssertEqual($0, .skip) }
        }
    }

    @MainActor
    func testManualCheckJoinsLaunchProbeAndCanImmediatelyCheckAgain() {
        let driver = UpdateDriver()
        let updater = recordingUpdater(driver)
        driver.probe(using: updater, manually: false)
        XCTAssertEqual(driver.manualCheckState, .idle)
        driver.probe(using: updater, manually: true)
        driver.probe(using: updater, manually: true)
        XCTAssertEqual(driver.manualCheckState, .checking)
        XCTAssertEqual(updater.probes, 1)

        let noUpdate = notFound(.onLatestVersion)
        driver.updaterDidNotFindUpdate(updater, error: noUpdate)
        driver.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: noUpdate)
        XCTAssertEqual(driver.manualCheckState, .upToDate)
        driver.probe(using: updater, manually: true)
        XCTAssertEqual(updater.probes, 2)
        driver.clearManualCheckFeedback()
        driver.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: noUpdate)
        XCTAssertEqual(driver.manualCheckState, .idle)
        XCTAssertEqual(updater.installRequests, 0)
    }

    @MainActor
    func testManualCheckOnlyReportsCurrentForConfirmedLatestAndCanRetryFailure() {
        let driver = UpdateDriver()
        let updater = recordingUpdater(driver)
        for error: Error? in [URLError(.notConnectedToInternet), notFound(.systemIsTooOld),
                              notFound(.unknown), notFound(.onLatestVersion, hasLatestItem: false), nil] {
            driver.probe(using: updater, manually: true)
            XCTAssertEqual(driver.manualCheckState, .checking)
            driver.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: error)
            XCTAssertEqual(driver.manualCheckState, .failed)
        }
        driver.probe(using: updater, manually: true)
        driver.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: notFound(.onNewerThanLatestVersion))
        XCTAssertEqual(driver.manualCheckState, .upToDate)
        driver.clearManualCheckFeedback()
        XCTAssertEqual(driver.manualCheckState, .idle)
        XCTAssertEqual(updater.installRequests, 0)
    }

    @MainActor
    func testManualRecheckOfKnownUpdateSurvivesTimeoutAndDetectsWithdrawalWithoutInstalling() {
        let driver = availableUpdate()
        let updater = recordingUpdater(driver)
        driver.probe(using: updater, manually: false)
        driver.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: URLError(.timedOut))
        XCTAssertEqual(driver.availableVersion, "1.2")
        XCTAssertEqual(driver.manualCheckState, .idle)
        XCTAssertNil(driver.failureMessage)
        driver.probe(using: updater, manually: true)
        XCTAssertEqual(driver.manualCheckState, .checking)
        XCTAssertEqual(updater.probes, 2)
        driver.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: URLError(.timedOut))
        XCTAssertEqual(driver.manualCheckState, .failed)
        XCTAssertEqual(driver.availableVersion, "1.2")
        driver.probe(using: updater, manually: true)
        let noUpdate = notFound(.onLatestVersion)
        driver.updaterDidNotFindUpdate(updater, error: noUpdate)
        driver.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: noUpdate)
        XCTAssertEqual(driver.manualCheckState, .upToDate)
        XCTAssertNil(driver.availableVersion)
        XCTAssertEqual(updater.probes, 3)
        XCTAssertEqual(updater.installRequests, 0)
    }

    @MainActor
    func testInstallationClickDuringProbeWaitsForItsResult() {
        for error: Error? in [nil, URLError(.networkConnectionLost)] {
            var driver: UpdateDriver!
            var updater: RecordingUpdater!
            let checker = UpdateChecker(startUpdater: { newDriver in
                driver = newDriver
                updater = self.recordingUpdater(newDriver)
                return updater
            })
            checker.startAutomaticChecks()
            defer { checker.stopAutomaticChecks() }
            driver.respondToOffer(version: "1.2", userInitiated: false) { XCTAssertEqual($0, .dismiss) }
            updater.simulateBusySession = true
            checker.install()
            checker.checkManually()
            checker.install()
            XCTAssertEqual(updater.probes, 1)
            XCTAssertEqual(updater.installRequests, 0)
            updater.simulateBusySession = false
            driver.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: error)
            XCTAssertEqual(updater.installRequests, error == nil ? 1 : 0)
            XCTAssertEqual(driver.isUpdating, error == nil)
            XCTAssertFalse(driver.isRelaunching)
        }
    }

    @MainActor
    func testLaunchAndHourlyChecksUseOneLoopAndStopWhenCancelled() async {
        let (times, signal) = AsyncStream<Duration>.makeStream()
        var now = Duration.zero
        let firstWait = expectation(description: "first hourly wait")
        let beforeDeadline = expectation(description: "still waiting just before the hour")
        let secondWait = expectation(description: "new hour starts after waking")
        var waits = [Duration]()
        var driver: UpdateDriver!
        var updater: RecordingUpdater!
        let checker = UpdateChecker(startUpdater: { newDriver in
            driver = newDriver
            updater = self.recordingUpdater(newDriver)
            return updater
        }, sleep: { duration in
            waits.append(duration)
            if waits.count == 1 { firstWait.fulfill() }
            if waits.count == 2 { secondWait.fulfill() }
            let deadline = now + duration
            for await instant in times {
                now = instant
                if now >= deadline { return }
                beforeDeadline.fulfill()
            }
            throw CancellationError()
        })
        checker.startAutomaticChecks()
        checker.startAutomaticChecks()
        XCTAssertEqual(updater.probes, 1)
        XCTAssertEqual(checker.manualCheckState, .idle)
        driver.updater(updater, didFinishUpdateCycleFor: .updateInformation, error: URLError(.timedOut))
        await fulfillment(of: [firstWait], timeout: 5)
        signal.yield(.seconds(3599))
        await fulfillment(of: [beforeDeadline], timeout: 5)
        XCTAssertEqual(updater.probes, 1)
        signal.yield(.seconds(5 * 3600))
        await fulfillment(of: [secondWait], timeout: 5)
        XCTAssertEqual(waits, [.seconds(3600), .seconds(3600)])
        XCTAssertEqual(updater.probes, 2)
        checker.stopAutomaticChecks()
        signal.finish()
        await Task.yield()
        XCTAssertEqual(updater.probes, 2)
        XCTAssertEqual(updater.installRequests, 0)
    }

    private func notFound(_ reason: SPUNoUpdateFoundReason, hasLatestItem: Bool = true) -> NSError {
        var info: [String: Any] = [SPUNoUpdateFoundReasonKey: NSNumber(value: reason.rawValue)]
        if hasLatestItem { info[SPULatestAppcastItemFoundKey] = SUAppcastItem.empty() }
        return NSError(domain: SUSparkleErrorDomain, code: Int(SUError.noUpdateError.rawValue), userInfo: info)
    }

    @MainActor
    private func recordingUpdater(_ driver: UpdateDriver) -> RecordingUpdater {
        RecordingUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: driver)
    }

    @MainActor
    private func assertProbeIsBlocked(_ driver: UpdateDriver, file: StaticString = #filePath, line: UInt = #line) {
        let updater = recordingUpdater(driver)
        driver.probe(using: updater, manually: false)
        driver.probe(using: updater, manually: true)
        XCTAssertEqual(driver.manualCheckState, .unavailable, file: file, line: line)
        XCTAssertEqual(updater.probes, 0, file: file, line: line)
    }

    @MainActor
    private func availableUpdate() -> UpdateDriver {
        let driver = UpdateDriver()
        driver.respondToOffer(version: "1.2", userInitiated: false) { XCTAssertEqual($0, .dismiss) }
        return driver
    }
}

@MainActor
private final class RecordingUpdater: SPUUpdater {
    private(set) var probes = 0
    private(set) var installRequests = 0

    var simulateBusySession = false
    override var sessionInProgress: Bool { simulateBusySession }

    override func checkForUpdateInformation() { probes += 1 }
    override func checkForUpdates() { installRequests += 1 }
}
