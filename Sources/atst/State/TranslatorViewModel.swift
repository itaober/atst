import Combine
import Foundation

@MainActor
final class TranslatorViewModel: ObservableObject {
    typealias ProviderBuilder = (TranslationProviderID, AppConfiguration) -> (any TranslationProvider)?
    enum BackDestination { case settings, result, input }
    private enum PageOrigin {
        case settings
        case result(TranslationRun)
    }
    typealias ImageTranslation = (AppConfiguration, Data, @escaping @MainActor (String) -> Void) async throws -> String

    @Published private(set) var state: TranslationState = .idle
    @Published private(set) var configuration: AppConfiguration
    @Published var inputText = ""
    /// What the result page has opened, carried into a pinned window so it
    /// shows the same page.
    @Published var expansion = ResultExpansion()

    private let settingsStore: SettingsStore
    private let selectedTextProvider = SelectedTextProvider()
    private let cache: TranslationCache
    private let stats: TranslationStats
    private let makeProvider: ProviderBuilder
    private let translateImage: ImageTranslation
    private var failures: [TranslationProviderID: ProviderFailures] = [:]
    private var activeRun: TranslationRun?
    private var observation: AnyCancellable?
    private var pendingImage: (data: Data, endpoint: URL)?
    private var origin: PageOrigin?
    private var resultCameFromInput = false
    private(set) var isGoingBack = false

    init(
        settingsStore: SettingsStore,
        cache: TranslationCache? = nil,
        stats: TranslationStats? = nil,
        makeProvider: @escaping ProviderBuilder = ProviderFactory.make,
        translateImage: @escaping ImageTranslation = { config, image, onDelta in
            try await ScreenshotVisionService(configuration: config).streamTranslateScreenshot(image, onDelta: onDelta)
        }
    ) {
        self.settingsStore = settingsStore
        self.configuration = settingsStore.configuration
        self.cache = cache ?? .shared
        self.stats = stats ?? .shared
        self.makeProvider = makeProvider
        self.translateImage = translateImage
        settingsStore.$configuration.assign(to: &$configuration)
    }

    func readCurrentSelection() async throws -> SelectedText {
        try await selectedTextProvider.selectedText()
    }

    private func stopRun() {
        observation = nil
        activeRun?.cancel()
        activeRun = nil
        pendingImage = nil
    }

    private func replace(with newState: TranslationState) {
        stopRun()
        if case .result(let run) = origin { run.cancel() }
        origin = nil
        resultCameFromInput = false
        isGoingBack = false
        inputText = ""
        state = newState
    }

    private func track(_ run: TranslationRun) {
        activeRun = run
        observation = run.$state.sink { [weak self] in self?.state = $0 }
    }

    var pinnableRun: TranslationRun? { state.canPin ? activeRun : nil }

    /// A pinned window works on the run by itself: editing, the glossary,
    /// other languages and retries go through its own view model. The run
    /// stays here too until `takePinnedRun()`, so a drag that is called off
    /// leaves this result untouched.
    func makePinned() -> TranslatorViewModel? {
        guard let run = pinnableRun else { return nil }
        let pinned = TranslatorViewModel(
            settingsStore: settingsStore, cache: cache, stats: stats,
            makeProvider: makeProvider, translateImage: translateImage
        )
        pinned.failures = failures
        pinned.expansion = expansion
        pinned.track(run)
        return pinned
    }

    func takePinnedRun() -> TranslationRun? {
        guard let run = activeRun else { return nil }
        activeRun = nil
        replace(with: .idle)
        return run
    }

    func cancelTranslation() { replace(with: .idle) }

    func showError(_ error: Error) { replace(with: .failure(DisplayError(error))) }

    func showInput(text: String = "", fromSettings: Bool = false) {
        replace(with: .input)
        inputText = text
        origin = fromSettings ? .settings : nil
    }

    /// Opens the editor on top of the current result. The result keeps running
    /// so going back never repeats a request.
    func editSource(_ text: String) {
        guard let run = activeRun else { return showInput(text: text) }
        cover(run)
        inputText = text
        state = .input
    }

    func editGlossary() {
        guard let run = activeRun, case .text(let segments) = run.state, GlossaryEntry.canSave(segments.source) else { return }
        let first = segments.allSegments.lazy.compactMap { segment -> String? in
            guard case .success(let output, _, _, _) = segment.state else { return nil }
            return output.items.first
        }.first ?? ""
        let saved = configuration.glossary.first { $0.matches(segments.source, target: segments.targetLanguage) }
        cover(run)
        state = .glossary(saved ?? .init(source: segments.source, translation: first, targetLanguage: segments.targetLanguage))
    }

    /// Back on the result, the term shows above the other translations when it
    /// applies to this text, the same way the next lookup will show it.
    func saveGlossary(_ term: GlossaryEntry) throws {
        guard case .glossary = state, case .result(let run) = origin else { return }
        var config = settingsStore.configuration
        config.saveTerm(term)
        try settingsStore.save(config)
        if case .text(var segments) = run.state, term.matches(segments.source, target: segments.targetLanguage) {
            segments.api.removeAll { $0.id == .glossary }
            segments.api.insert(glossarySegment(term.translation), at: 0)
            run.state = .text(segments)
        }
        goBack()
    }

    private func cover(_ run: TranslationRun) {
        observation = nil
        activeRun = nil
        origin = .result(run)
        isGoingBack = false
    }

    func submitInput(_ text: String) {
        resultCameFromInput = true
        isGoingBack = false
        translate(text, ocrLines: nil)
    }

    var backDestination: BackDestination? {
        guard state.takesTyping else { return resultCameFromInput ? .input : nil }
        switch origin {
        case .settings: return .settings
        case .result: return .result
        case nil: return nil
        }
    }

    func goBack() {
        switch backDestination {
        case .input:
            stopRun()
            resultCameFromInput = false
            isGoingBack = true
            state = .input
        case .result:
            guard case .result(let run) = origin else { return }
            origin = nil
            isGoingBack = true
            track(run)
        case .settings, nil:
            return
        }
    }

    func translateSelection(_ selection: SelectedText, ocrLines: String? = nil) {
        replace(with: .idle)
        translate(selection.text, ocrLines: ocrLines)
    }

    func changeTarget(to language: String) {
        guard case .text(let segments) = state, language != segments.targetLanguage,
              TargetLanguagePreset.all.contains(language) else { return }
        translate(segments.source, ocrLines: segments.ocrLines, choice: .init(source: segments.choice.source, target: language))
    }

    /// nil returns to automatic detection.
    func changeSource(to code: String?) {
        guard case .text(let segments) = state, code != segments.choice.source else { return }
        let target = segments.choice.target.flatMap { TargetLanguagePreset.primaryCode($0) == code ? nil : $0 }
        translate(segments.source, ocrLines: segments.ocrLines, choice: .init(source: code, target: target))
    }

    func refresh() {
        guard case .text(let segments) = state else { return }
        translate(segments.source, ocrLines: segments.ocrLines, choice: segments.choice, bypassCache: true)
    }

    func showGeneralSettings() { settingsStore.requestedPage = .general }
    func showOnlineSettings() { settingsStore.requestedPage = .online }
    func showAISettings() { settingsStore.requestedPage = .ai }

    func disableAPIProvider(_ id: TranslationProviderID) {
        var config = settingsStore.configuration
        guard let index = config.apiProviders.firstIndex(where: { $0.id == id.rawValue }) else { return }
        config.apiProviders[index].enabled = false
        do {
            try settingsStore.save(config)
        } catch {
            activeRun?.update(id, .failure(DisplayError(error)))
            return
        }
        failures[id] = nil
        activeRun?.cancel(id)
        if case .text(var segments) = state {
            segments.api.removeAll { $0.id == id }
            activeRun?.state = .text(segments)
        }
    }

    func retry(_ id: TranslationProviderID) {
        guard let run = activeRun, case .text(let segments) = run.state,
              let segment = segments.allSegments.first(where: { $0.id == id }),
              case .failure = segment.state, enabledIDs.contains(id) else { return }
        var config = configuration
        config.targetLanguage = segments.targetLanguage
        config.sourceLanguage = segments.choice.source
        guard let provider = makeProvider(id, config) else { return }
        run.update(id, .loading)
        stats.recordTranslation()
        stats.recordCacheMiss()
        start(provider, run: run, text: segments.source, key: cacheKey(id, segments.source, config))
    }

    private func glossarySegment(_ translation: String) -> ProviderSegment {
        ProviderSegment(
            id: .glossary, displayName: L.pick("Glossary", "术语表"), modelHint: nil,
            state: .success(
                output: .init(result: translation, items: [translation]),
                latencyMs: nil, fromCache: false, cacheInfo: nil
            )
        )
    }

    private var enabledIDs: [TranslationProviderID] {
        var ids = configuration.apiEnabled ? configuration.enabledAPIProviderKinds : []
        if configuration.aiEnabled { ids.append(.ai) }
        return ids
    }

    private func translate(_ raw: String, ocrLines: String?, choice: LanguageChoice = .init(), bypassCache: Bool = false) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return showInput() }
        guard text.utf8.count <= TranslationInput.maxBytes else { return showInput(text: text) }
        stopRun()
        state = .idle
        var config = configuration
        let detected = LanguageDetector.detect(text).flatMap { $0.confidence >= 0.5 ? $0.code : nil }
        let source = choice.source ?? detected
        config.sourceLanguage = choice.source
        config.targetLanguage = choice.target ?? automaticTarget(text, source: source, isChosen: choice.source != nil)
        var segments = TextSegments(
            source: text, api: [], ai: nil, ocrLines: ocrLines,
            sourceLanguage: source, targetLanguage: config.targetLanguage, choice: choice
        )
        if let match = config.glossary.first(where: { $0.matches(text, target: config.targetLanguage) }) {
            segments.api = [glossarySegment(match.translation)]
            stats.recordTranslation()
            track(TranslationRun(.text(segments)))
            return
        }

        var requests: [(any TranslationProvider, String)] = []
        for id in enabledIDs {
            guard let provider = makeProvider(id, config) else { continue }
            let key = cacheKey(id, text, config)
            var segment = ProviderSegment(id: id, displayName: provider.displayName, modelHint: provider.modelHint, state: .loading)
            if !bypassCache, let hit = cache.get(key: key) {
                segment.state = .success(
                    output: hit.output, latencyMs: nil, fromCache: true,
                    cacheInfo: .init(cachedAt: hit.createdAt, source: hit.source)
                )
            } else if !bypassCache, let record = failures[id], record.paused(at: Date()) {
                segment.state = .failure(DisplayError(AppError.providerCoolingDown(name: provider.displayName)))
                segment.consecutiveFailures = record.count
            } else {
                requests.append((provider, key))
            }
            if id == .ai { segments.ai = segment } else { segments.api.append(segment) }
        }
        let run = TranslationRun(.text(segments))
        track(run)
        if !segments.bothDisabled { stats.recordTranslation() }
        if !requests.isEmpty { stats.recordCacheMiss() }
        for (provider, key) in requests {
            start(provider, run: run, text: text, key: key)
        }
    }

    private func automaticTarget(_ text: String, source: String?, isChosen: Bool) -> String {
        let primary = configuration.targetLanguage
        let secondary = configuration.secondaryTargetLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secondary.isEmpty, secondary != primary, let code = LanguageCode.bcp47(from: primary) else {
            return primary
        }
        let target = LanguageDetector.primary(code)
        if !isChosen, target == "zh", text.count == 1, text.unicodeScalars.first?.properties.isIdeographic == true {
            return secondary
        }
        guard let source else { return primary }
        return LanguageDetector.primary(source) == target ? secondary : primary
    }

    private func start(_ provider: any TranslationProvider, run: TranslationRun, text: String, key: String) {
        let id = provider.id
        run.start(id) { [weak self, weak run] in
            guard let self, let run else { return }
            let started = Date()
            do {
                for try await emission in provider.translate(text: text) {
                    try Task.checkCancellation()
                    if !emission.isFinal {
                        run.update(id, .streaming(raw: emission.raw, output: emission.output))
                        continue
                    }
                    guard !emission.output.items.isEmpty, !emission.output.result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AppError.emptyTranslation }
                    failures[id] = nil
                    let latency = Int(Date().timeIntervalSince(started) * 1000)
                    run.update(id, .success(output: emission.output, latencyMs: latency, fromCache: false, cacheInfo: nil))
                    if Self.shouldCache(source: text, output: emission.output) {
                        cache.put(key: key, source: id == .ai ? .ai : .api, output: emission.output)
                    }
                    return
                }
                throw AppError.incompleteTranslation
            } catch {
                guard !Task.isCancelled else { return }
                failures[id, default: ProviderFailures()].record(at: Date())
                run.update(id, .failure(DisplayError(error)), failures: failures[id]?.count ?? 1)
            }
        }
    }

    private func cacheKey(_ id: TranslationProviderID, _ text: String, _ config: AppConfiguration) -> String {
        if id == .ai {
            return TranslationCache.makeAIKey(text: text, configuration: config)
        }
        return TranslationCache.makeProviderKey(
            providerID: id, text: text, sourceLanguage: config.sourceLanguage, targetLanguage: config.targetLanguage
        )
    }

    private static func shouldCache(source: String, output: TranslationOutput) -> Bool {
        guard source.count <= 200, !source.contains(where: \.isNewline),
              !source.localizedCaseInsensitiveContains("http://"),
              !source.localizedCaseInsensitiveContains("https://"),
              !output.untranslatable, let first = output.items.first,
              !first.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).isEmpty else { return false }
        return first != source || output.hasDescription || output.hasPhonetic
    }

    func beginScreenshotOCR() {
        replace(with: .screenshotLoading(
            message: L.pick("Recognising text on this Mac…", "正在本机识别文字…"),
            model: "", source: L.pick("Screenshot", "截图翻译")
        ))
    }

    func requestImageTranslation(_ capture: ScreenshotCapture) {
        requestImageTranslation(capture.imageData)
    }

    private func requestImageTranslation(_ data: Data) {
        let model = configuration.screenshotModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = configuration.aiEnabled && !model.isEmpty ? configuration.chatCompletionsURL : nil
        let consent = ImageConsent(destination: endpoint?.host, model: model, ocrEnabled: configuration.screenshotUseVisionOCR)
        replace(with: .imageConfirmation(consent))
        if let endpoint { pendingImage = (data, endpoint) }
    }

    func confirmImage(_ id: UUID) {
        guard case .imageConfirmation(let consent) = state, consent.id == id, let pending = pendingImage else { return }
        guard configuration.aiEnabled, configuration.chatCompletionsURL == pending.endpoint,
              configuration.screenshotModel.trimmingCharacters(in: .whitespacesAndNewlines) == consent.model else {
            return requestImageTranslation(pending.data)
        }
        let image = pending.data
        pendingImage = nil
        let config = configuration
        let source = L.pick("Screenshot", "截图翻译")
        let run = TranslationRun(.screenshotLoading(
            message: L.pick("Translating…", "翻译中…"), model: consent.model, source: source
        ))
        track(run)
        stats.recordTranslation()
        stats.recordCacheMiss()
        run.start(.ai) { [weak run, translateImage] in
            guard let run else { return }
            do {
                let raw = try await translateImage(config, image) { [weak run] delta in
                    guard let run, !Task.isCancelled else { return }
                    let previous: String
                    if case .screenshotStreaming(let raw, _, _, _) = run.state { previous = raw }
                    else { previous = "" }
                    let updated = previous + delta
                    run.state = .screenshotStreaming(
                        raw: updated, output: TranslationOutputParser.parse(updated), model: consent.model, source: source
                    )
                }
                try Task.checkCancellation()
                let output = try TranslationOutputParser.parseScreenshot(raw)
                run.state = .screenshotSuccess(output: output, source: source, model: consent.model)
            } catch {
                guard !Task.isCancelled else { return }
                run.state = .failure(DisplayError(error))
            }
        }
    }
}
