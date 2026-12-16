import XCTest
@testable import atst

final class AICacheTests: XCTestCase {
    @MainActor func testCacheDistinguishesCaseAndProviderButTrimsOuterWhitespace() async {
        func key(_ text: String, provider: TranslationProviderID = .google) -> String {
            TranslationCache.makeProviderKey(providerID: provider, text: text, targetLanguage: "简体中文")
        }
        XCTAssertNotEqual(key("US"), key("us"))
        XCTAssertNotEqual(key("US"), key("US", provider: .microsoft))
        XCTAssertEqual(key("  US\n"), key("US"))
        XCTAssertFalse(key("Unexpected content").contains("Unexpected content"))
    }

    @MainActor func testCacheIncludesModelEndpointTargetEffectiveRulesAndMatchedTerms() async {
        var config = AppConfiguration.defaultConfig
        config.baseURL = "https://first.example/v1"
        config.targetLanguage = "简体中文"
        config.textModel = "demo"
        config.smartExplanationEnabled = true
        func key() -> String { TranslationCache.makeAIKey(text: "A bank", configuration: config) }
        let initial = key()
        XCTAssertNotEqual(initial, TranslationCache.makeAIKey(text: "a bank", configuration: config))
        config.baseURL = "https://second.example/v1"
        XCTAssertNotEqual(initial, key())
        config.baseURL = "https://first.example/v1/"
        XCTAssertEqual(initial, key())
        config.textModel = "another"
        XCTAssertNotEqual(initial, key())
        config.textModel = "demo"
        config.targetLanguage = "English"
        XCTAssertNotEqual(initial, key())
        config.targetLanguage = "简体中文"
        config.systemPrompt = "Formal"
        let formal = key()
        XCTAssertNotEqual(initial, formal)
        config.smartExplanationPrompt = "Examples"
        let examples = key()
        XCTAssertNotEqual(formal, examples)
        config.glossary = [.init(source: "bank", translation: "银行", targetLanguage: "简体中文")]
        XCTAssertNotEqual(examples, key())
        XCTAssertFalse(key().contains("first.example"))
        XCTAssertFalse(key().contains("Formal"))
    }

    @MainActor func testPersistenceRemovesStaleAndDuplicateEntriesAndHonorsClear() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("translations.json")
        let result = TranslationOutput(result: "你好", items: ["你好"], phonetic: nil, description: nil)
        let key = TranslationCache.makeProviderKey(providerID: .google, text: "Hello", targetLanguage: "简体中文")
        func entry(_ id: String) -> TranslationCache.Entry {
            .init(key: id, source: .api, createdAt: Date(), lastUsedAt: Date(), output: result)
        }
        let old = [entry("v1|hello"), entry("v2|google|en|hello"), entry(key), entry(key)]
        try JSONEncoder().encode(old).write(to: file)
        let cache = TranslationCache(directory: directory)
        XCTAssertEqual(cache.apiCount, 1)
        XCTAssertEqual(cache.get(key: key)?.output, result)
        cache.configure(enabled: true, ttlDays: 10, maxEntries: 1)
        let newerKey = TranslationCache.makeAIKey(text: "Good day", configuration: .defaultConfig)
        cache.put(key: newerKey, source: .ai, output: result)
        XCTAssertNil(cache.get(key: key))
        XCTAssertEqual(cache.aiCount, 1)
        cache.configure(enabled: false, ttlDays: 10, maxEntries: 1)
        XCTAssertNil(cache.get(key: newerKey))
        cache.clear()
        XCTAssertEqual(cache.aiCount, 0)
        XCTAssertEqual(cache.totalBytes, 0)
        XCTAssertEqual(TranslationCache(directory: directory).apiCount, 0)
    }
}
