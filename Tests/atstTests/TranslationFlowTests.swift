import XCTest
@testable import atst

private struct TestService: TranslationProvider {
    let id: TranslationProviderID
    let stream: AsyncThrowingStream<TranslationProviderEmission, Error>
    var displayName: String { id.rawValue }
    var modelHint: String? { nil }

    func translate(text: String) -> AsyncThrowingStream<TranslationProviderEmission, Error> { stream }
}

@MainActor
private final class TranslationFixture {
    typealias Response = AsyncThrowingStream<TranslationProviderEmission, Error>.Continuation

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let store: SettingsStore
    let cache: TranslationCache
    let stats: TranslationStats
    var services: [TranslationProviderID: Response] = [:]
    var sentImages: [Data] = []
    var slow = false

    lazy var vm = TranslatorViewModel(
        settingsStore: store, cache: cache, stats: stats,
        makeProvider: { [unowned self] id, _ in
            let pair = AsyncThrowingStream<TranslationProviderEmission, Error>.makeStream()
            self.services[id] = pair.continuation
            return TestService(id: id, stream: pair.stream)
        },
        translateImage: { [unowned self] _, data, report in
            self.sentImages.append(data)
            report("<atst-result><atst-item>未识别")
            if self.slow {
                try? await Task.sleep(nanoseconds: 500_000_000)
                report("到过期回复")
                throw AppError.noScreenshotText
            }
            return "<atst-result><atst-item>未识别到设备</atst-item></atst-result>"
        }
    )

    init(_ edit: (inout AppConfiguration) -> Void = { _ in }) {
        var config = AppConfiguration.defaultConfig
        config.targetLanguage = "简体中文"
        config.secondaryTargetLanguage = "English"
        config.apiEnabled = true
        config.aiEnabled = false
        edit(&config)
        store = SettingsStore(configuration: config)
        cache = TranslationCache(directory: folder)
        stats = TranslationStats(directory: folder)
    }

    func close() {
        vm.cancelTranslation()
        for response in services.values { response.finish() }
        cache.clear()
        try? FileManager.default.removeItem(at: folder)
    }

    var segments: TextSegments? {
        guard case .text(let segments) = vm.state else { return nil }
        return segments
    }

    func query(_ text: String, ocr: String? = nil) {
        vm.translateSelection(.init(text: text, anchorRect: nil), ocrLines: ocr)
    }

    func send(_ text: String, from id: TranslationProviderID = .google, final: Bool = true) {
        let output = TranslationOutput(result: text, items: text.isEmpty ? [] : [text])
        services[id]?.yield(.init(output: output, raw: text, isFinal: final))
        if final { services[id]?.finish() }
    }

    func fail(_ id: TranslationProviderID = .google) {
        services[id]?.finish(throwing: AppError.emptyTranslation)
    }

    func capture(_ number: UInt8) throws -> UUID {
        vm.requestImageTranslation(.init(imageData: Data([number]), anchorPoint: .zero, recognisedRect: nil))
        guard case .imageConfirmation(let consent) = vm.state else { throw AppError.noScreenshotText }
        return consent.id
    }

    func wait(_ check: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let limit = ContinuousClock.now.advanced(by: .seconds(3))
        while !check() {
            guard ContinuousClock.now < limit else {
                XCTFail("Timed out waiting for a state change", file: file, line: line)
                return
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
    }

    func settle() async throws {
        try await wait {
            self.segments?.allSegments.allSatisfy {
                switch $0.state {
                case .success, .failure: return true
                case .streaming, .loading: return false
                }
            } == true
        }
    }
}

@MainActor
final class TranslationFlowTests: XCTestCase {
    func testCaseSensitiveResultsRefreshAndStatistics() async throws {
        let test = TranslationFixture { $0.secondaryTargetLanguage = "" }
        defer { test.close() }
        test.query("US")
        test.send("美国")
        try await test.settle()
        test.query("us")
        XCTAssertFalse(test.segments?.hasAnyContent ?? true)
        test.send("我们")
        try await test.settle()
        test.query("us")
        guard case .success(let output, _, true, _) = test.segments?.api.first?.state else {
            return XCTFail("Expected the lowercase entry to be cached")
        }
        XCTAssertEqual(output.result, "我们")
        test.vm.refresh()
        XCTAssertFalse(test.segments?.hasAnyContent ?? true)
        test.send("我们俩")
        try await test.settle()
        XCTAssertEqual(test.stats.dailyCounts(days: 1).first?.total, 4)
        XCTAssertEqual(test.stats.dailyCounts(days: 1).first?.new, 3)
        test.stats.clear()
        XCTAssertEqual(test.cache.apiCount, 2)
        XCTAssertEqual(test.stats.dailyCounts(days: 1).first?.total, 0)
    }

    func testChangingTargetOnlyAffectsCurrentRequestAndWorksAfterOcr() async throws {
        let test = TranslationFixture()
        defer { test.close() }
        test.query("软件更新", ocr: "软件\n更新")
        XCTAssertEqual(test.segments?.targetLanguage, "English")
        test.vm.changeTarget(to: "日本語")
        XCTAssertEqual(test.segments?.targetLanguage, "日本語")
        XCTAssertEqual(test.segments?.ocrLines, "软件\n更新")
        test.vm.refresh()
        XCTAssertEqual(test.segments?.targetLanguage, "日本語")
        XCTAssertEqual(test.store.configuration.targetLanguage, "简体中文")
        test.query("Hello, world.")
        XCTAssertEqual(test.segments?.targetLanguage, "简体中文")
        XCTAssertNil(test.segments?.ocrLines)
        test.query("行")
        XCTAssertEqual(test.segments?.targetLanguage, "English")
        test.vm.showInput(text: test.vm.state.sourceText)
        XCTAssertEqual(test.vm.inputText, "行")
        test.vm.cancelTranslation()
        XCTAssertTrue(test.vm.inputText.isEmpty)
    }

    func testChosenSourceLanguageRepicksTargetAndKeepsItsOwnCache() async throws {
        let test = TranslationFixture()
        defer { test.close() }
        test.query("chat")
        test.send("聊天")
        try await test.settle()
        test.vm.changeSource(to: "fr")
        XCTAssertEqual(test.segments?.sourceLanguage, "fr")
        XCTAssertFalse(test.segments?.hasAnyContent ?? true)
        test.send("猫")
        try await test.settle()
        test.vm.changeSource(to: "zh")
        XCTAssertEqual(test.segments?.targetLanguage, "English")
        test.vm.changeSource(to: nil)
        XCTAssertEqual(test.segments?.targetLanguage, "简体中文")
        guard case .success(let output, _, true, _) = test.segments?.api.first?.state else {
            return XCTFail("Expected the automatic result to come from the cache")
        }
        XCTAssertEqual(output.result, "聊天")
    }

    func testGoingBackWalksTheSamePathWithoutNewRequests() async throws {
        let test = TranslationFixture { $0.secondaryTargetLanguage = "" }
        defer { test.close() }
        test.query("hello")
        XCTAssertNil(test.vm.backDestination)
        test.vm.editSource("hello")
        XCTAssertEqual(test.vm.backDestination, .result)
        test.send("你好")
        test.vm.goBack()
        try await test.settle()
        XCTAssertEqual(test.segments?.api.first?.state.output.result, "你好")
        XCTAssertNil(test.vm.backDestination)

        test.vm.editSource("hello")
        test.vm.inputText = "world"
        test.vm.submitInput("world")
        XCTAssertEqual(test.vm.backDestination, .input)
        test.vm.goBack()
        XCTAssertEqual(test.vm.inputText, "world")
        XCTAssertEqual(test.vm.backDestination, .result)
        test.vm.goBack()
        XCTAssertEqual(test.segments?.source, "hello")
        XCTAssertEqual(test.stats.dailyCounts(days: 1).first?.total, 2)

        test.vm.showInput(fromSettings: true)
        XCTAssertEqual(test.vm.backDestination, .settings)
        test.query("again")
        XCTAssertNil(test.vm.backDestination)
    }

    func testRetryOnlyOneServiceAndStopStaleWrites() async throws {
        let test = TranslationFixture {
            $0.setComparison(true)
            $0.setProvider(.microsoft, enabled: true)
        }
        defer { test.close() }
        test.query("First")
        let late = test.services[.google]
        test.query("Second")
        late?.finish(throwing: AppError.incompleteTranslation)
        test.send("第二")
        test.fail(.microsoft)
        try await test.settle()
        let initial = test.segments?.api.first
        test.vm.retry(.microsoft)
        XCTAssertEqual(test.segments?.api.first, initial)
        test.send("第二条", from: .microsoft)
        try await test.settle()
        XCTAssertEqual(test.segments?.source, "Second")
        XCTAssertEqual(test.segments?.api.map(\.state.output.result), ["第二", "第二条"])
        XCTAssertEqual(test.segments?.api.first?.consecutiveFailures, 0)
    }

    func testPauseManualRecoveryAndDisableLastSource() async throws {
        let test = TranslationFixture()
        defer { test.close() }
        for _ in 0..<3 {
            test.query("Example")
            test.fail()
            try await test.settle()
        }
        test.query("Another example")
        XCTAssertEqual(test.segments?.api.first?.consecutiveFailures, 3)
        XCTAssertEqual(test.stats.dailyCounts(days: 1).first?.new, 3)
        test.vm.retry(.google)
        test.send("又一个例子")
        try await test.settle()
        XCTAssertEqual(test.segments?.api.first?.consecutiveFailures, 0)
        test.vm.disableAPIProvider(.google)
        XCTAssertTrue(test.segments?.bothDisabled == true)
        XCTAssertTrue(test.store.configuration.enabledAPIProviderKinds.isEmpty)
        test.vm.showOnlineSettings()
        XCTAssertEqual(test.store.requestedPage, .online)
        var failures = ProviderFailures()
        let now = Date()
        for _ in 0..<3 { failures.record(at: now) }
        XCTAssertTrue(failures.paused(at: now.addingTimeInterval(59)))
        XCTAssertFalse(failures.paused(at: now.addingTimeInterval(60)))
    }

    func testPinFinishesOnlyItsOwnRequestAndNewQueryIsIndependent() async throws {
        let test = TranslationFixture { $0.aiEnabled = true }
        defer { test.close() }
        test.query("First")
        test.send("第一")
        test.send("第", from: .ai, final: false)
        try await test.wait { test.segments?.ai?.state.output.result == "第" }
        let pinned = try XCTUnwrap(test.vm.takePinnedRun())
        defer { pinned.cancel() }
        let stream = try XCTUnwrap(test.services[.ai])
        test.query("Second")
        test.send("第二")
        test.send("第二条", from: .ai)
        stream.yield(.init(output: .init(result: "第一条", items: ["第一条"]), raw: "", isFinal: true))
        stream.finish()
        try await test.settle()
        try await test.wait { pinned.state.currentOutput.result == "第一条" }
        XCTAssertEqual(pinned.state.sourceText, "First")
        XCTAssertEqual(test.vm.state.currentOutput.result, "第二条")
    }

    func testPinnedWindowKeepsWorkingOnItsOwnResult() async throws {
        let test = TranslationFixture()
        defer { test.close() }
        test.query("First")
        test.send("第一")
        try await test.settle()
        let pinned = try XCTUnwrap(test.vm.makePinned())
        XCTAssertNotNil(test.vm.takePinnedRun())
        defer { pinned.cancelTranslation() }

        test.query("Second")
        test.send("第二")
        try await test.settle()
        XCTAssertEqual(pinned.state.currentOutput.result, "第一")

        pinned.editSource("First")
        XCTAssertEqual(pinned.backDestination, .result)
        pinned.goBack()
        XCTAssertEqual(pinned.state.sourceText, "First")
        XCTAssertEqual(test.vm.state.currentOutput.result, "第二")
    }

    func testEmptyAndInterruptedStreamsAreRetriableAndNeverCached() async throws {
        let test = TranslationFixture()
        defer { test.close() }
        test.query("Sample")
        test.send("半", final: false)
        test.services[.google]?.finish()
        try await test.settle()
        guard case .failure = test.segments?.api.first?.state else { return XCTFail() }
        test.vm.retry(.google)
        test.send("")
        try await test.settle()
        guard case .failure = test.segments?.api.first?.state else { return XCTFail() }
        XCTAssertEqual(test.cache.apiCount, 0)
    }

    func testImageConsentIsBoundToOneSelectionAndIgnoredAfterDismissal() async throws {
        let test = TranslationFixture {
            $0.aiEnabled = true
            $0.screenshotModel = "vision"
            $0.baseURL = "https://example.org/v1"
        }
        defer { test.close() }
        let previous = try test.capture(1)
        let current = try test.capture(2)
        guard case .imageConfirmation(let consent) = test.vm.state else { return XCTFail() }
        XCTAssertEqual(consent.destination, "example.org")
        test.vm.confirmImage(previous)
        XCTAssertTrue(test.sentImages.isEmpty)
        test.vm.confirmImage(current)
        test.vm.confirmImage(current)
        try await test.wait { test.vm.state.currentOutput.result == "未识别到设备" }
        XCTAssertEqual(test.sentImages, [Data([2])])
        let discarded = try test.capture(3)
        test.vm.cancelTranslation()
        test.vm.confirmImage(discarded)
        XCTAssertEqual(test.vm.state, .idle)
        XCTAssertEqual(test.sentImages.count, 1)
    }

    func testChangingTheServicePathRequiresNewImageConsent() async throws {
        let test = TranslationFixture {
            $0.aiEnabled = true
            $0.screenshotModel = "vision"
            $0.baseURL = "https://example.org/first/v1"
        }
        defer { test.close() }
        let original = try test.capture(8)
        var config = test.store.configuration
        config.baseURL = "https://example.org/second/v1"
        try test.store.save(config)
        test.vm.confirmImage(original)
        guard case .imageConfirmation(let new) = test.vm.state else { return XCTFail() }
        XCTAssertNotEqual(new.id, original)
        XCTAssertTrue(test.sentImages.isEmpty)
        test.vm.confirmImage(new.id)
        try await test.wait { test.sentImages.count == 1 }
        XCTAssertEqual(test.sentImages, [Data([8])])
    }

    func testDisabledAICannotSendAndLateScreenshotCannotReplaceEditor() async throws {
        let test = TranslationFixture {
            $0.screenshotModel = "vision"
            $0.baseURL = "https://example.org/v1"
        }
        defer { test.close() }
        let blocked = try test.capture(4)
        test.vm.confirmImage(blocked)
        XCTAssertTrue(test.sentImages.isEmpty)
        var cfg = test.store.configuration
        cfg.aiEnabled = true
        try test.store.save(cfg)
        test.slow = true
        let permitted = try test.capture(5)
        test.vm.confirmImage(permitted)
        try await test.wait { test.vm.state.currentOutput.result == "未识别" }
        test.vm.showInput(text: "Next")
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(test.vm.state, .input)
        XCTAssertEqual(test.vm.inputText, "Next")
    }

    func testOversizedInputCanStillBeEditedWithoutContactingServices() async {
        let test = TranslationFixture()
        defer { test.close() }
        let source = String(repeating: "A", count: TranslationInput.maxBytes + 1)
        test.query(source)
        XCTAssertEqual(test.vm.state, .input)
        XCTAssertEqual(test.vm.inputText.count, source.count)
        XCTAssertTrue(test.services.isEmpty)
    }

    func testGlossaryMatchesExactTermAndTargetWithoutSending() async throws {
        let test = TranslationFixture {
            $0.glossary = [.init(source: "SLA", translation: "服务级别协议", targetLanguage: "zh-CN")]
        }
        defer { test.close() }
        test.query("SLA")
        XCTAssertTrue(test.services.isEmpty)
        XCTAssertEqual(test.segments?.api.first?.id, .glossary)
        XCTAssertEqual(test.vm.state.currentOutput.result, "服务级别协议")
        test.vm.editGlossary()
        guard case .glossary(let saved) = test.vm.state else { return XCTFail("glossary form not shown") }
        XCTAssertEqual(saved.translation, "服务级别协议")
        test.vm.goBack()
        test.vm.changeTarget(to: "English")
        XCTAssertEqual(test.segments?.api.first?.id, .google)
        test.query("sla")
        XCTAssertEqual(test.segments?.api.first?.id, .google)
        XCTAssertTrue(GlossaryEntry.normalized([.init(source: "ok\nno", translation: "test", targetLanguage: "English")]).isEmpty)
    }

    func testSavingATermFromTheResultKeepsEveryTranslationWithoutNewRequests() async throws {
        let test = TranslationFixture { $0.secondaryTargetLanguage = "" }
        defer { test.close() }
        test.query("bank")
        test.send("银行")
        try await test.settle()
        test.vm.editGlossary()
        XCTAssertEqual(test.vm.state, .glossary(.init(source: "bank", translation: "银行", targetLanguage: "简体中文")))
        XCTAssertEqual(test.vm.backDestination, .result)
        try test.vm.saveGlossary(.init(source: "bank", translation: "河岸", targetLanguage: "简体中文"))
        XCTAssertEqual(test.store.configuration.glossary.first?.translation, "河岸")
        XCTAssertEqual(test.segments?.api.map(\.id), [.glossary, .google])
        XCTAssertEqual(test.segments?.api.last?.state.output.result, "银行")
        XCTAssertNil(test.vm.backDestination)
        XCTAssertEqual(test.stats.dailyCounts(days: 1).first?.total, 1)

        test.vm.editGlossary()
        guard case .glossary(let saved) = test.vm.state else { return XCTFail("glossary form not shown") }
        XCTAssertEqual(saved.translation, "河岸")
        try test.vm.saveGlossary(.init(source: "bank", translation: "Bank", targetLanguage: "English"))
        XCTAssertEqual(test.segments?.api.first?.state.output.result, "河岸")
        XCTAssertEqual(test.store.configuration.glossary.count, 2)
    }
}
