import Sparkle
import XCTest
@testable import atst

final class UpdateCheckerTests: XCTestCase {
    @MainActor
    func testDevelopmentBuildDoesNotOfferAnUpdate() {
        let checker = UpdateChecker()
        checker.checkInBackground()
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
        XCTAssertFalse(driver.shouldProbe)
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
        XCTAssertFalse(driver.shouldProbe)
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
            XCTAssertFalse(driver.shouldProbe)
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
    private func availableUpdate() -> UpdateDriver {
        let driver = UpdateDriver()
        driver.respondToOffer(version: "1.2", userInitiated: false) { XCTAssertEqual($0, .dismiss) }
        return driver
    }
}
