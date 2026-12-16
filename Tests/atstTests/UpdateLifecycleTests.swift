import XCTest
@testable import atst

final class UpdateLifecycleTests: XCTestCase {
    func testAccessibilityIsOfferedOnlyOnceEvenAfterAnUpdate() throws {
        let suite = "atst.launch-test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(PermissionChecker.shouldRequestAccessibilityOnLaunch(defaults: defaults, isTrusted: false))
        XCTAssertFalse(PermissionChecker.shouldRequestAccessibilityOnLaunch(defaults: defaults, isTrusted: false))
        defaults.set("v0.5.0", forKey: "atst.accessibilityPromptedVersion")
        XCTAssertFalse(PermissionChecker.shouldRequestAccessibilityOnLaunch(defaults: defaults, isTrusted: false))
    }

    func testExistingSettingsOrPriorGrantDoNotTriggerAnotherPrompt() throws {
        let suite = "atst.upgrade-test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(PermissionChecker.shouldRequestAccessibilityOnLaunch(defaults: defaults, isTrusted: true))
        XCTAssertFalse(PermissionChecker.shouldRequestAccessibilityOnLaunch(defaults: defaults, isTrusted: false))
        defaults.removePersistentDomain(forName: suite)
        defaults.set(Data(), forKey: AppConfiguration.storageKey)
        XCTAssertFalse(PermissionChecker.shouldRequestAccessibilityOnLaunch(defaults: defaults, isTrusted: false))
    }

    func testRelaunchWaitsForAllProvidersAndUnsubmittedInput() {
        let partial = SegmentState.streaming(raw: "", output: .empty)
        let done = SegmentState.success(output: .empty, latencyMs: nil, fromCache: false, cacheInfo: nil)
        let failure = DisplayError(AppError.emptyTranslation)
        let complete = ProviderSegment(id: .google, displayName: "Google", modelHint: nil, state: done)
        var segments = TextSegments(source: "Test", api: [complete], ai: nil)
        XCTAssertFalse(TranslationState.text(segments).hasUnfinishedWork)
        segments.api.append(.init(id: .microsoft, displayName: "Microsoft", modelHint: nil, state: .loading))
        XCTAssertTrue(TranslationState.text(segments).hasUnfinishedWork)
        segments.api[1].state = .failure(failure)
        XCTAssertFalse(TranslationState.text(segments).hasUnfinishedWork)
        segments.ai = .init(id: .ai, displayName: "AI", modelHint: nil, state: partial)
        XCTAssertTrue(TranslationState.text(segments).hasUnfinishedWork)
        XCTAssertTrue(TranslationState.input.hasUnfinishedWork)
        XCTAssertTrue(TranslationState.imageConfirmation(.init(destination: nil, model: "", ocrEnabled: true)).hasUnfinishedWork)
        XCTAssertTrue(TranslationState.screenshotLoading(message: "", model: "", source: "").hasUnfinishedWork)
        XCTAssertTrue(TranslationState.screenshotStreaming(raw: "", output: .empty, model: "", source: "").hasUnfinishedWork)
        XCTAssertFalse(TranslationState.screenshotSuccess(output: .empty, source: "", model: "").hasUnfinishedWork)
        XCTAssertFalse(TranslationState.failure(failure).hasUnfinishedWork)
        XCTAssertFalse(TranslationState.idle.hasUnfinishedWork)
    }
}
