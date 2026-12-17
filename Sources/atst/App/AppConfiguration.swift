import Foundation

enum AppearanceMode: String, Codable, CaseIterable, Equatable {
    case auto
    case light
    case dark
}

/// Persisted enablement / ordering for a single API provider (Google,
/// Microsoft, …). `id` matches the `TranslationProviderID` rawValue so we
/// can resolve it back to a concrete `TranslationProvider` at runtime.
struct APIProviderEntry: Codable, Equatable, Identifiable {
    var id: String
    var enabled: Bool

    init(id: String, enabled: Bool) {
        self.id = id
        self.enabled = enabled
    }

    init(kind: TranslationProviderID, enabled: Bool) {
        self.id = kind.rawValue
        self.enabled = enabled
    }

    var kind: TranslationProviderID? { TranslationProviderID(rawValue: id) }
}

struct AppConfiguration: Codable, Equatable {
    // MARK: - Translation mode
    /// AI segment (top-level toggle). When off, the tooltip skips the AI
    /// section entirely — both segments may be on at the same time.
    var aiEnabled: Bool
    /// API segment (top-level toggle). When on, every enabled provider in
    /// `apiProviders` runs in parallel and renders as a row above the AI
    /// section.
    var apiEnabled: Bool
    var apiProviders: [APIProviderEntry]
    var compareProviders = false

    // MARK: - AI provider config
    var baseURL: String
    var access = TranslationAccess()

    var apiKey: String {
        get {
            guard let current = chatCompletionsURL?.absoluteString, current == access.aiEndpoint else { return "" }
            return access.ai
        }
        set {
            access.ai = newValue
            access.aiEndpoint = newValue.isEmpty ? nil : chatCompletionsURL?.absoluteString
        }
    }

    var azureKey: String {
        get { access.azure }
        set { access.azure = newValue }
    }

    var googleCloudKey: String {
        get { access.googleCloud }
        set { access.googleCloud = newValue }
    }

    var deepLKey: String {
        get { access.deepL }
        set { access.deepL = newValue }
    }

    var azureRegion = ""
    var deepLPro = false
    var glossary: [GlossaryEntry] = []
    var textModel: String
    var screenshotModel: String
    /// Source language chosen for a single translation, as a primary code
    /// ("fr"). nil detects it. Never saved.
    var sourceLanguage: String? = nil
    var targetLanguage: String
    /// Used instead of `targetLanguage` when the source is already in the
    /// target language (Chinese ⇄ English for most users). Empty disables
    /// the swap.
    var secondaryTargetLanguage: String
    var systemPrompt: String
    var smartExplanationPrompt: String
    var timeoutSeconds: Double
    var phoneticEnabled: Bool
    var smartExplanationEnabled: Bool
    var smartExplanationExpandedByDefault: Bool

    // MARK: - Screenshot
    var screenshotUseVisionOCR: Bool
    /// BCP-47 codes Vision should try when recognising. Order matters —
    /// Vision prefers earlier entries on ambiguity. Defaults to
    /// Simplified Chinese + English + Japanese.
    var ocrLanguages: [String]

    // MARK: - Cross-cutting
    var appearanceMode: AppearanceMode
    /// UI language preference. `.auto` follows the system locale (zh-* →
    /// Chinese, else English); the other cases hard-override.
    var uiLanguage: UILanguage
    var cacheEnabled: Bool
    var cacheTTLDays: Int
    var cacheMaxEntries: Int
    var textHotKey: KeyboardShortcutConfig
    var screenshotHotKey: KeyboardShortcutConfig
    /// When on, pinned notes survive Spaces / desktop switches by joining
    /// every Space (`.canJoinAllSpaces`). Default off because most users
    /// pin a note in the context of one desktop and expect it to stay
    /// there. Opt-in for the "follow me everywhere" workflow.
    var pinnedNoteFollowsAcrossSpaces: Bool
    /// Registers the app as a login item via `SMAppService`. Only takes
    /// effect from a bundled .app — `swift run` builds log and skip.
    var launchAtLogin: Bool

    static let defaultAPIProviders: [APIProviderEntry] = [
        .init(kind: .google, enabled: true),
        .init(kind: .microsoft, enabled: false),
        .init(kind: .azure, enabled: false),
        .init(kind: .googleCloud, enabled: false),
        .init(kind: .deepL, enabled: false)
    ]

    /// Default screenshot OCR languages — Simplified Chinese, English,
    /// Japanese. Covers the bulk of typical user input; settings lets the
    /// user add/remove from the full curated list.
    static let defaultOCRLanguages: [String] = ["zh-Hans", "en-US", "ja-JP"]

    static let defaultConfig = AppConfiguration(
        aiEnabled: false,
        apiEnabled: true,
        apiProviders: defaultAPIProviders,
        baseURL: "http://localhost:11434/v1",
        apiKey: "",
        textModel: "",
        screenshotModel: "",
        targetLanguage: L.isChinese ? "简体中文" : "English",
        secondaryTargetLanguage: L.isChinese ? "English" : "简体中文",
        systemPrompt: "",
        smartExplanationPrompt: "",
        // 10s default — long enough for typical word/sentence translations
        // even on a slow LLM, short enough that users notice quickly when
        // the endpoint is unreachable.
        timeoutSeconds: 10,
        phoneticEnabled: false,
        smartExplanationEnabled: false,
        smartExplanationExpandedByDefault: false,
        appearanceMode: .auto,
        uiLanguage: .auto,
        cacheEnabled: true,
        cacheTTLDays: 90,
        cacheMaxEntries: 2000,
        textHotKey: .defaultText,
        screenshotHotKey: .defaultScreenshot,
        screenshotUseVisionOCR: true,
        ocrLanguages: defaultOCRLanguages,
        pinnedNoteFollowsAcrossSpaces: false,
        launchAtLogin: false
    )

    static let storageKey = "atst.configuration.v1"

    init(
        aiEnabled: Bool = false,
        apiEnabled: Bool = true,
        apiProviders: [APIProviderEntry] = AppConfiguration.defaultAPIProviders,
        baseURL: String,
        apiKey: String,
        textModel: String,
        screenshotModel: String,
        targetLanguage: String,
        secondaryTargetLanguage: String = "",
        systemPrompt: String,
        smartExplanationPrompt: String,
        timeoutSeconds: Double,
        phoneticEnabled: Bool = false,
        smartExplanationEnabled: Bool = false,
        smartExplanationExpandedByDefault: Bool = false,
        appearanceMode: AppearanceMode = .auto,
        uiLanguage: UILanguage = .auto,
        cacheEnabled: Bool = true,
        cacheTTLDays: Int = 90,
        cacheMaxEntries: Int = 2000,
        textHotKey: KeyboardShortcutConfig = .defaultText,
        screenshotHotKey: KeyboardShortcutConfig = .defaultScreenshot,
        screenshotUseVisionOCR: Bool = true,
        ocrLanguages: [String] = AppConfiguration.defaultOCRLanguages,
        pinnedNoteFollowsAcrossSpaces: Bool = false,
        launchAtLogin: Bool = false
    ) {
        self.aiEnabled = aiEnabled
        self.apiEnabled = apiEnabled
        self.apiProviders = apiProviders
        self.compareProviders = apiProviders.filter(\.enabled).count > 1
        self.baseURL = baseURL
        self.textModel = textModel
        self.screenshotModel = screenshotModel
        self.targetLanguage = targetLanguage
        self.secondaryTargetLanguage = secondaryTargetLanguage
        self.systemPrompt = systemPrompt
        self.smartExplanationPrompt = smartExplanationPrompt
        self.timeoutSeconds = timeoutSeconds
        self.phoneticEnabled = phoneticEnabled
        self.smartExplanationEnabled = smartExplanationEnabled
        self.smartExplanationExpandedByDefault = smartExplanationExpandedByDefault
        self.appearanceMode = appearanceMode
        self.uiLanguage = uiLanguage
        self.cacheEnabled = cacheEnabled
        self.cacheTTLDays = cacheTTLDays
        self.cacheMaxEntries = cacheMaxEntries
        self.textHotKey = textHotKey
        self.screenshotHotKey = screenshotHotKey
        self.screenshotUseVisionOCR = screenshotUseVisionOCR
        self.ocrLanguages = ocrLanguages
        self.pinnedNoteFollowsAcrossSpaces = pinnedNoteFollowsAcrossSpaces
        self.launchAtLogin = launchAtLogin
        self.apiKey = apiKey
    }

    // Credentials live only in the keychain, never in the defaults payload.
    private enum CodingKeys: String, CodingKey {
        case aiEnabled, apiEnabled, apiProviders, compareProviders, baseURL, textModel, screenshotModel
        case targetLanguage, secondaryTargetLanguage, systemPrompt, smartExplanationPrompt
        case timeoutSeconds, phoneticEnabled, smartExplanationEnabled, smartExplanationExpandedByDefault
        case appearanceMode, uiLanguage, cacheEnabled, cacheTTLDays, cacheMaxEntries
        case textHotKey, screenshotHotKey, screenshotUseVisionOCR, ocrLanguages
        case pinnedNoteFollowsAcrossSpaces, launchAtLogin, azureRegion, deepLPro, glossary
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppConfiguration.defaultConfig

        aiEnabled = try container.decodeIfPresent(Bool.self, forKey: .aiEnabled) ?? defaults.aiEnabled
        apiEnabled = try container.decodeIfPresent(Bool.self, forKey: .apiEnabled) ?? defaults.apiEnabled
        let savedProviders = try container.decodeIfPresent([APIProviderEntry].self, forKey: .apiProviders)
            ?? defaults.apiProviders
        var seen = Set<String>()
        apiProviders = savedProviders.filter { entry in
            defaults.apiProviders.contains(where: { $0.id == entry.id }) && seen.insert(entry.id).inserted
        }
        for provider in defaults.apiProviders where !seen.contains(provider.id) {
            apiProviders.append(.init(id: provider.id, enabled: false))
        }

        compareProviders = try container.decodeIfPresent(Bool.self, forKey: .compareProviders) ?? false
        if apiProviders.filter(\.enabled).count > 1 { compareProviders = true }
        baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? defaults.baseURL
        azureRegion = try container.decodeIfPresent(String.self, forKey: .azureRegion) ?? ""
        deepLPro = try container.decodeIfPresent(Bool.self, forKey: .deepLPro) ?? false
        glossary = GlossaryEntry.normalized(try container.decodeIfPresent([GlossaryEntry].self, forKey: .glossary) ?? [])
        textModel = try container.decodeIfPresent(String.self, forKey: .textModel) ?? defaults.textModel
        screenshotModel = try container.decodeIfPresent(String.self, forKey: .screenshotModel) ?? defaults.screenshotModel
        targetLanguage = try container.decodeIfPresent(String.self, forKey: .targetLanguage) ?? defaults.targetLanguage
        secondaryTargetLanguage = try container.decodeIfPresent(String.self, forKey: .secondaryTargetLanguage) ?? defaults.secondaryTargetLanguage
        if secondaryTargetLanguage == targetLanguage { secondaryTargetLanguage = "" }
        systemPrompt = try container.decodeIfPresent(String.self, forKey: .systemPrompt) ?? defaults.systemPrompt
        smartExplanationPrompt = try container.decodeIfPresent(String.self, forKey: .smartExplanationPrompt) ?? defaults.smartExplanationPrompt
        if systemPrompt == previousSystemPrompt { systemPrompt = "" }
        if smartExplanationPrompt == previousSmartExplanationPrompt { smartExplanationPrompt = "" }
        timeoutSeconds = try container.decodeIfPresent(Double.self, forKey: .timeoutSeconds) ?? defaults.timeoutSeconds
        phoneticEnabled = try container.decodeIfPresent(Bool.self, forKey: .phoneticEnabled) ?? defaults.phoneticEnabled
        smartExplanationEnabled = try container.decodeIfPresent(Bool.self, forKey: .smartExplanationEnabled) ?? defaults.smartExplanationEnabled
        smartExplanationExpandedByDefault = try container.decodeIfPresent(Bool.self, forKey: .smartExplanationExpandedByDefault) ?? defaults.smartExplanationExpandedByDefault
        appearanceMode = try container.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? defaults.appearanceMode
        uiLanguage = try container.decodeIfPresent(UILanguage.self, forKey: .uiLanguage) ?? defaults.uiLanguage
        cacheEnabled = try container.decodeIfPresent(Bool.self, forKey: .cacheEnabled) ?? defaults.cacheEnabled
        cacheTTLDays = try container.decodeIfPresent(Int.self, forKey: .cacheTTLDays) ?? defaults.cacheTTLDays
        cacheMaxEntries = try container.decodeIfPresent(Int.self, forKey: .cacheMaxEntries) ?? defaults.cacheMaxEntries
        textHotKey = try container.decodeIfPresent(KeyboardShortcutConfig.self, forKey: .textHotKey) ?? defaults.textHotKey
        screenshotHotKey = try container.decodeIfPresent(KeyboardShortcutConfig.self, forKey: .screenshotHotKey) ?? defaults.screenshotHotKey
        screenshotUseVisionOCR = try container.decodeIfPresent(Bool.self, forKey: .screenshotUseVisionOCR) ?? defaults.screenshotUseVisionOCR
        ocrLanguages = try container.decodeIfPresent([String].self, forKey: .ocrLanguages) ?? defaults.ocrLanguages
        if ocrLanguages.isEmpty {
            // Healing — if a user somehow saved an empty list, restore the
            // default so OCR still works without manual intervention.
            ocrLanguages = defaults.ocrLanguages
        }
        pinnedNoteFollowsAcrossSpaces = try container.decodeIfPresent(Bool.self, forKey: .pinnedNoteFollowsAcrossSpaces) ?? defaults.pinnedNoteFollowsAcrossSpaces
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? defaults.launchAtLogin
        clampLimits()
    }

    mutating func clampLimits() {
        timeoutSeconds = max(1, min(timeoutSeconds, 300))
        cacheTTLDays = max(1, min(cacheTTLDays, 365))
        cacheMaxEntries = max(100, min(cacheMaxEntries, 50_000))
    }

    mutating func setComparison(_ enabled: Bool) {
        compareProviders = enabled
        if !enabled, let first = apiProviders.first(where: \.enabled)?.kind {
            setProvider(first, enabled: true)
        }
    }

    mutating func setProvider(_ kind: TranslationProviderID, enabled: Bool) {
        guard let index = apiProviders.firstIndex(where: { $0.kind == kind }) else { return }
        if enabled && !compareProviders {
            for other in apiProviders.indices where other != index {
                apiProviders[other].enabled = false
            }
        }
        apiProviders[index].enabled = enabled
    }

    var chatCompletionsURL: URL? {
        OpenAICompatibleClient.endpoint(for: baseURL)
    }

    var sampleText: String {
        let intoEnglish = LanguageCode.bcp47(from: targetLanguage) == "en"
        if smartExplanationEnabled || phoneticEnabled { return intoEnglish ? "银行" : "bank" }
        return intoEnglish ? "请重新打开应用。" : "Please reopen the app."
    }

    var effectiveSystemPrompt: String {
        let preference = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return preference.isEmpty ? TranslationDefaults.systemPrompt : preference
    }

    var effectiveSmartExplanationPrompt: String {
        let preference = smartExplanationPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return preference.isEmpty ? TranslationDefaults.smartExplanationPrompt : preference
    }

    var resettingPreferences: AppConfiguration {
        var defaults = AppConfiguration.defaultConfig
        defaults.access = access
        defaults.baseURL = baseURL
        defaults.textModel = textModel
        defaults.screenshotModel = screenshotModel
        defaults.azureRegion = azureRegion
        defaults.deepLPro = deepLPro
        defaults.glossary = glossary
        return defaults
    }

    mutating func selectLanguage(_ language: String, reverse: Bool) {
        if reverse {
            guard language != targetLanguage else { return }
            secondaryTargetLanguage = language
        } else {
            if language == secondaryTargetLanguage {
                secondaryTargetLanguage = targetLanguage
            }
            targetLanguage = language
        }
    }

    var conflictingShortcuts: Bool {
        textHotKey.keyCode == screenshotHotKey.keyCode && textHotKey.modifiers == screenshotHotKey.modifiers
    }

    /// Subset of `apiProviders` that's currently enabled AND maps to a
    /// known built-in provider. Order preserved from settings.
    var enabledAPIProviderKinds: [TranslationProviderID] {
        guard apiEnabled else { return [] }
        return apiProviders.compactMap { entry in
            guard entry.enabled, let kind = entry.kind else { return nil }
            return kind
        }
    }
}

private let previousSystemPrompt = """
You are atst (a-i-text-select-translate). Translate the user's input into the target language.

Translation rules:
- Produce natural, accurate, idiomatic text in the target language; avoid over-paraphrasing.
- Preserve identifier-like fragments verbatim: code snippets, shell commands, file paths, variable / function / class / API names, error messages, Markdown markers, and URLs.
- When prose and code are mixed, translate the prose only and leave code tokens as they are.
- If the input is already in the target language, echo it unchanged.
- No greetings, prefaces, or self-commentary in your output.
"""

private let previousSmartExplanationPrompt = """
When the input is a word, short phrase, term, or abbreviation, emit a dictionary-style entry:
- Bold the original term; include the IPA in slashes if you are confident about pronunciation.
- List 1–4 senses, each labelled with part of speech and a short English example sentence with its translation into the target language.
- For technical frameworks, products, or abbreviations (e.g. SwiftUI, Kubernetes, LLM), add a "💡 Explanation" paragraph (2–3 sentences) covering what it is, the domain, and a typical use case.

When the input is a sentence or paragraph:
- Add a note only if the source contains an idiom / proverb / well-known quotation. Provide the meaning and, if known, the origin.
- Add notes for technical terms / product names / framework names — one short line per term.
- If nothing fits, leave the explanation empty rather than padding.
"""
