import XCTest
@testable import atst

final class UpdateLifecycleTests: XCTestCase {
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
