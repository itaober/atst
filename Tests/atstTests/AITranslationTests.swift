import XCTest
@testable import atst

final class AITranslationTests: XCTestCase {
    private let output = "<atst-result><atst-item>你好</atst-item></atst-result>"

    func testStreamingDoesNotShowTagFragmentsOrTreatPartialOutputAsFinal() {
        for fragment in ["<atst-res", "<atst-result>", "<atst-result><atst-i"] {
            XCTAssertEqual(TranslationOutputParser.parse(fragment), .empty)
        }
        let preview = "<atst-result><atst-item>你好</ats"
        XCTAssertEqual(TranslationOutputParser.parse(preview).items, ["你好"])
        XCTAssertThrowsError(try TranslationOutputParser.parseFinal(preview))
    }

    func testRejectsEmptyMalformedTruncatedAndExtraneousResults() {
        let invalid = [
            "", "Done", "<atst-result></atst-result>",
            "<atst-result><atst-item> </atst-item></atst-result>",
            "<atst-result><atst-item>半句</atst-result>",
            "<atst-result><atst-item>半句</atst-item>",
            "<atst-result><atst-item>文本<atst-item>嵌套</atst-item></atst-item></atst-result>",
            "intro " + output, output + " tail", output + output,
            output + "<atst-desc>半句", output + "<atst-desc>X</atst-desc><atst-desc>Y</atst-desc>",
            output + "<atst-translatable>maybe</atst-translatable>",
            output + "<atst-translatable></atst-translatable>", "<atst-no-text/>"
        ]
        for value in invalid {
            XCTAssertThrowsError(try TranslationOutputParser.parseFinal(value), value)
        }
    }

    func testCompleteRepliesAreAcceptedWhateverTheOrderOfOptionalTags() throws {
        let replies = [
            "<atst-result><atst-item>ATST</atst-item><atst-translatable>false</atst-translatable></atst-result>",
            "<atst-translatable>false</atst-translatable><atst-result><atst-item>ATST</atst-item></atst-result>",
            "<atst-result><atst-item></atst-item><atst-item>ATST</atst-item></atst-result><atst-translatable>false</atst-translatable>"
        ]
        for reply in replies {
            let parsed = try TranslationOutputParser.parseFinal(reply)
            XCTAssertEqual(parsed.items, ["ATST"], reply)
            XCTAssertTrue(parsed.untranslatable, reply)
        }
    }

    func testTranslationPreservesCodeLineBreaksAndOptionalFields() throws {
        let raw = """
        <atst-result>
          <atst-item>if a < b && c > 2

        - &amp; <p>hello</p></atst-item>
          <atst-item>第二项</atst-item>
        </atst-result>
        <atst-phonetic></atst-phonetic>
        <atst-desc>**解释**</atst-desc>
        <atst-translatable>false</atst-translatable>
        """
        let parsed = try TranslationOutputParser.parseFinal(raw)
        XCTAssertEqual(parsed.items, ["if a < b && c > 2\n\n- &amp; <p>hello</p>", "第二项"])
        XCTAssertNil(parsed.phonetic)
        XCTAssertEqual(parsed.description, "**解释**")
        XCTAssertTrue(parsed.untranslatable)
        XCTAssertEqual(parsed, TranslationOutputParser.parse(raw))
    }

    func testOnlyExplicitNoTextSignalIsAnEmptyScreenshot() throws {
        for message in ["未识别到设备", "No text messages today", "No translatable text"] {
            let result = try TranslationOutputParser.parseScreenshot("<atst-result><atst-item>\(message)</atst-item></atst-result>")
            XCTAssertEqual(result.result, message)
        }
        XCTAssertThrowsError(try TranslationOutputParser.parseScreenshot(" <atst-no-text/>\n")) {
            guard case AppError.noScreenshotText = $0 else { return XCTFail() }
        }
        XCTAssertThrowsError(try TranslationOutputParser.parseScreenshot("")) {
            guard case AppError.aiReplyMalformed = $0 else { return XCTFail() }
        }
    }

    func testPromptOnlySendsRelevantRulesAndTerms() {
        var config = AppConfiguration.defaultConfig
        config.targetLanguage = "简体中文"
        config.phoneticEnabled = false
        config.smartExplanationEnabled = true
        config.smartExplanationPrompt = "A custom note"
        config.glossary = [
            .init(source: "bank", translation: "银行", targetLanguage: "简体中文"),
            .init(source: "bank", translation: "banque", targetLanguage: "Français"),
            .init(source: "ban", translation: "禁止", targetLanguage: "简体中文"),
            .init(source: "bike", translation: "自行车", targetLanguage: "简体中文")
        ]
        let prompt = OpenAIProvider(configuration: config).buildPromptRequest(for: "A bank")
        XCTAssertFalse(prompt.systemContent.contains("atst-phonetic"))
        XCTAssertFalse(prompt.systemContent.contains("IPA"))
        XCTAssertTrue(prompt.systemContent.contains("A custom note"))
        XCTAssertTrue(prompt.userContent.contains("银行"))
        for other in ["banque", "禁止", "自行车"] { XCTAssertFalse(prompt.userContent.contains(other)) }
        config.phoneticEnabled = true
        config.smartExplanationEnabled = false
        let lookup = OpenAIProvider(configuration: config).buildPromptRequest(for: "bank")
        XCTAssertTrue(lookup.systemContent.contains("atst-phonetic"))
        XCTAssertFalse(lookup.systemContent.contains("A custom note"))
        let sentence = OpenAIProvider(configuration: config).buildPromptRequest(for: "Please restart the app.")
        XCTAssertFalse(sentence.systemContent.contains("atst-phonetic"))
        XCTAssertFalse(sentence.systemContent.contains("A custom note"))
    }

    func testDisabledOptionalFieldsAreSuppressedEvenIfReturned() throws {
        var config = AppConfiguration.defaultConfig
        config.phoneticEnabled = false
        config.smartExplanationEnabled = false
        let request = OpenAIProvider(configuration: config).buildPromptRequest(for: "Hello")
        let raw = output + "<atst-phonetic>IPA</atst-phonetic><atst-desc>Note</atst-desc>"
        let parsed = try TranslationOutputParser.parseFinal(raw)
        let result = request.emission(parsed, raw: raw, final: true).output
        XCTAssertNil(result.phonetic)
        XCTAssertNil(result.description)
    }

    func testLongInputFailsBeforeSending() async {
        var config = AppConfiguration.defaultConfig
        config.textModel = "example"
        config.baseURL = ""
        let provider = OpenAIProvider(configuration: config)
        do {
            for try await _ in provider.translate(text: String(repeating: "A", count: 50_001)) {
                XCTFail("Unexpected result")
            }
            XCTFail("Expected text length error")
        } catch AppError.textTooLong {
        } catch {
            XCTFail("Unexpected error")
        }
    }

    func testScreenshotPromptUsesBothTargetLanguagesAndExplicitEmptyMarker() {
        var config = AppConfiguration.defaultConfig
        config.targetLanguage = "简体中文"
        config.secondaryTargetLanguage = "Deutsch"
        let prompt = ScreenshotVisionService(configuration: config).screenshotSystemPrompt()
        XCTAssertTrue(prompt.contains("简体中文"))
        XCTAssertTrue(prompt.contains("Deutsch"))
        XCTAssertTrue(prompt.contains("<atst-no-text/>"))
    }
}
