import XCTest
@testable import atst

final class SettingsTests: XCTestCase {
    private final class MemoryAccess: TranslationAccessStore {
        var stored = TranslationAccess()
        var rejectWrite = false
        var writes = 0

        func read() -> TranslationAccess { stored }

        func write(_ value: TranslationAccess) throws {
            if rejectWrite { throw SettingsError.keychain }
            writes += 1
            stored = value
        }
    }

    @MainActor
    private func withStore(
        environment: [String: String] = [:],
        initial: Data? = nil,
        access: MemoryAccess = MemoryAccess(),
        _ body: (SettingsStore, UserDefaults, MemoryAccess) throws -> Void
    ) throws {
        let suite = "atst.settings.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        if let initial { defaults.set(initial, forKey: AppConfiguration.storageKey) }
        let store = SettingsStore(defaults: defaults, accessStore: access, environment: environment)
        try body(store, defaults, access)
    }

    private func savedJSON(_ defaults: UserDefaults) throws -> [String: Any] {
        let data = try XCTUnwrap(defaults.data(forKey: AppConfiguration.storageKey))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testOnlyGoogleEnabledOnFirstRunAndComparisonIsExplicit() throws {
        var config = AppConfiguration.defaultConfig
        XCTAssertEqual(config.enabledAPIProviderKinds, [.google])
        XCTAssertFalse(config.aiEnabled)
        XCTAssertFalse(config.compareProviders)
        config.setProvider(.microsoft, enabled: true)
        XCTAssertEqual(config.enabledAPIProviderKinds, [.microsoft])
        config.setComparison(true)
        config.setProvider(.google, enabled: true)
        XCTAssertEqual(config.enabledAPIProviderKinds, [.google, .microsoft])
        config.setComparison(false)
        XCTAssertEqual(config.enabledAPIProviderKinds, [.google])
        config.apiEnabled = false
        XCTAssertTrue(config.enabledAPIProviderKinds.isEmpty)
    }

    func testLegacySettingsKeepOrderAndEnabledServicesWithoutEnablingNewOnes() throws {
        let legacy = try JSONSerialization.data(withJSONObject: [
            "apiProviders": [
                ["id": TranslationProviderID.microsoft.rawValue, "enabled": true],
                ["id": TranslationProviderID.google.rawValue, "enabled": true],
                ["id": TranslationProviderID.microsoft.rawValue, "enabled": false],
                ["id": TranslationProviderID.ai.rawValue, "enabled": true],
                ["id": TranslationProviderID.glossary.rawValue, "enabled": true]
            ]
        ])
        let config = try JSONDecoder().decode(AppConfiguration.self, from: legacy)
        XCTAssertEqual(config.enabledAPIProviderKinds, [.microsoft, .google])
        XCTAssertTrue(config.compareProviders)
        XCTAssertEqual(config.apiProviders.compactMap(\.kind), [.microsoft, .google, .azure, .googleCloud, .deepL])
    }

    func testMissingProviderIsNotEnabledOnUpgrade() throws {
        let legacy = try JSONSerialization.data(withJSONObject: [
            "apiProviders": [["id": TranslationProviderID.microsoft.rawValue, "enabled": true]]
        ])
        let config = try JSONDecoder().decode(AppConfiguration.self, from: legacy)
        XCTAssertEqual(config.enabledAPIProviderKinds, [.microsoft])
        XCTAssertFalse(config.compareProviders)
    }

    func testDefaultPromptsFollowLanguageAndCustomRulesRoundTrip() throws {
        var config = AppConfiguration.defaultConfig
        XCTAssertEqual(config.effectiveSystemPrompt, TranslationDefaults.systemPrompt)
        XCTAssertEqual(config.effectiveSmartExplanationPrompt, TranslationDefaults.smartExplanationPrompt)
        config.systemPrompt = "Use a friendly tone."
        config.smartExplanationPrompt = "Give one example."
        let decoded = try JSONDecoder().decode(AppConfiguration.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded.effectiveSystemPrompt, config.systemPrompt)
        XCTAssertEqual(decoded.effectiveSmartExplanationPrompt, config.smartExplanationPrompt)
    }

    func testReverseLanguageSwapAndShortcutConflictIgnoreDisplayName() {
        var config = AppConfiguration.defaultConfig
        config.targetLanguage = "English"
        config.secondaryTargetLanguage = "日本語"
        config.selectLanguage("日本語", reverse: false)
        XCTAssertEqual(config.secondaryTargetLanguage, "English")
        config.selectLanguage("日本語", reverse: true)
        XCTAssertEqual(config.secondaryTargetLanguage, "English")
        config.selectLanguage("", reverse: true)
        XCTAssertTrue(config.secondaryTargetLanguage.isEmpty)
        XCTAssertFalse(config.conflictingShortcuts)
        config.screenshotHotKey = config.textHotKey
        config.screenshotHotKey.displayName = "Option D"
        XCTAssertTrue(config.conflictingShortcuts)
    }

    @MainActor
    func testLegacyAccessMovesOnlyAfterSuccessfulWriteAndCanRetry() async throws {
        let sample = AppConfiguration.defaultConfig.sampleText
        let legacy = try JSONSerialization.data(withJSONObject: ["apiKey": sample, "textModel": "demo"])
        let access = MemoryAccess()
        access.rejectWrite = true
        try withStore(initial: legacy, access: access) { store, defaults, access in
            XCTAssertNotNil(store.loadError)
            XCTAssertFalse(store.configuration.aiEnabled)
            XCTAssertFalse(store.configuration.apiEnabled)
            XCTAssertThrowsError(try store.save(.defaultConfig))
            XCTAssertTrue(defaults.data(forKey: AppConfiguration.storageKey) == legacy)
            access.rejectWrite = false
            store.reload()
            XCTAssertNil(store.loadError)
            XCTAssertTrue(store.configuration.apiKey == sample)
            XCTAssertTrue(access.stored.ai == sample)
            XCTAssertTrue(try savedJSON(defaults)["apiKey"] == nil)
            XCTAssertEqual(store.configuration.textModel, "demo")
            store.reload()
            XCTAssertEqual(access.writes, 1)
        }
    }

    @MainActor
    func testStoredSettingsExcludeAllServiceAccessAndEditsAreAtomic() async throws {
        try withStore { store, defaults, access in
            var config = store.configuration
            config.apiKey = config.sampleText
            config.azureKey = config.sampleText
            config.googleCloudKey = config.sampleText
            config.deepLKey = config.sampleText
            config.azureRegion = "  EASTUS  "
            config.cacheTTLDays = 1000
            config.cacheMaxEntries = 1
            config.timeoutSeconds = 0
            try store.save(config)
            let json = try savedJSON(defaults)
            for name in ["apiKey", "azureKey", "googleCloudKey", "deepLKey", "access"] {
                XCTAssertTrue(json[name] == nil)
            }
            XCTAssertTrue(access.stored == config.access)
            XCTAssertEqual(store.configuration.azureRegion, "eastus")
            XCTAssertEqual(store.configuration.cacheTTLDays, 365)
            XCTAssertEqual(store.configuration.cacheMaxEntries, 100)
            XCTAssertEqual(store.configuration.timeoutSeconds, 1)
            config = store.configuration
            try store.save(config)
            XCTAssertEqual(access.writes, 1)
            access.rejectWrite = true
            config.azureKey = ""
            config.textModel = "demo"
            XCTAssertThrowsError(try store.save(config))
            XCTAssertFalse(store.configuration.azureKey.isEmpty)
            XCTAssertTrue(store.configuration.textModel.isEmpty)
            XCTAssertEqual(try savedJSON(defaults)["textModel"] as? String, "")
        }
    }

    @MainActor
    func testLaunchOverridesNeverPersistOrReplaceAnExistingAccount() async throws {
        let original = AppConfiguration.defaultConfig
        let initial = try JSONEncoder().encode(original)
        let access = MemoryAccess()
        var local = original
        local.apiKey = local.sampleText
        access.stored = local.access
        let temporary = "https://example.org/v1"
        let environment = [
            "ATST_AI_BASE_URL": temporary,
            "ATST_API_KEY": original.targetLanguage,
            "ATST_TEXT_MODEL": "session",
            "ATST_SCREENSHOT_MODEL": "vision",
            "ATST_TARGET_LANGUAGE": original.secondaryTargetLanguage
        ]
        try withStore(environment: environment, initial: initial, access: access) { store, defaults, access in
            var config = store.configuration
            XCTAssertEqual(config.baseURL, temporary)
            XCTAssertTrue(config.apiKey == original.targetLanguage)
            XCTAssertEqual(config.textModel, "session")
            XCTAssertEqual(config.targetLanguage, original.secondaryTargetLanguage)
            XCTAssertEqual(config.secondaryTargetLanguage, original.targetLanguage)
            config.cacheEnabled = false
            try store.save(config)
            let data = try XCTUnwrap(defaults.data(forKey: AppConfiguration.storageKey))
            let saved = try JSONDecoder().decode(AppConfiguration.self, from: data)
            XCTAssertEqual(saved.baseURL, original.baseURL)
            XCTAssertEqual(saved.textModel, original.textModel)
            XCTAssertEqual(saved.screenshotModel, original.screenshotModel)
            XCTAssertEqual(saved.targetLanguage, original.targetLanguage)
            XCTAssertEqual(saved.secondaryTargetLanguage, original.secondaryTargetLanguage)
            XCTAssertFalse(saved.cacheEnabled)
            XCTAssertTrue(saved.apiKey.isEmpty)
            XCTAssertEqual(access.writes, 0)
            XCTAssertTrue(access.stored == local.access)
        }
    }

    @MainActor
    func testChangingTheEndpointDoesNotReuseAccessAndResetKeepsServiceSettings() async throws {
        var config = AppConfiguration.defaultConfig
        config.apiKey = config.sampleText
        config.azureKey = config.sampleText
        config.azureRegion = "eastus"
        config.deepLPro = true
        config.textModel = "demo"
        config.smartExplanationEnabled = true
        config.glossary = [GlossaryEntry(source: "File", translation: "文件", targetLanguage: "简体中文")]
        let originalURL = config.baseURL
        config.baseURL = "https://example.org/v1"
        XCTAssertTrue(config.apiKey.isEmpty)
        config.baseURL = originalURL
        XCTAssertFalse(config.apiKey.isEmpty)
        let store = SettingsStore(configuration: config)
        try store.save(config.resettingPreferences)
        XCTAssertEqual(store.configuration.textModel, "demo")
        XCTAssertEqual(store.configuration.azureRegion, "eastus")
        XCTAssertTrue(store.configuration.deepLPro)
        XCTAssertEqual(store.configuration.glossary, config.glossary)
        XCTAssertTrue(store.configuration.access == config.access)
        XCTAssertFalse(store.configuration.smartExplanationEnabled)
    }

    func testLoginItemTurnsOnOnceAndOnlyForNewInstalls() throws {
        let installed = "/Applications/atst.app"
        let cases: [(earlier: String?, path: String, turnsOn: Int, offered: Bool)] = [
            (nil, installed, 1, true),
            (AppConfiguration.storageKey, installed, 0, true),
            (LoginItem.earlierLaunchKey, installed, 0, true),
            (nil, "/Volumes/atst/atst.app", 0, false),
            (nil, "/private/var/folders/x/AppTranslocation/y/d/atst.app", 0, false),
        ]
        for item in cases {
            let suite = "atst.settings.tests." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            if let key = item.earlier { defaults.set(Data("{}".utf8), forKey: key) }
            var turnedOn = 0
            LoginItem.turnOnForNewInstall(defaults: defaults, bundlePath: item.path) { turnedOn += 1 }
            LoginItem.turnOnForNewInstall(defaults: defaults, bundlePath: item.path) { turnedOn += 1 }
            XCTAssertEqual(turnedOn, item.turnsOn, item.path)
            XCTAssertEqual(defaults.bool(forKey: LoginItem.offeredKey), item.offered, item.path)
        }
    }
}
