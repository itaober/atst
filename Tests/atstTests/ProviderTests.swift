import XCTest
@testable import atst

final class ProviderTests: XCTestCase {
    func testBlankLinesAreLocalForAllNewlineConventions() throws {
        for separator in ["\n", "\r\n", "\r", "\u{2028}"] {
            let batch = LineBatch(text: ["Open", "", "  ", "Save"].joined(separator: separator))
            XCTAssertEqual(batch.payload, ["Open", "Save"])
            XCTAssertEqual(batch.merge(["打开", "保存"]), "打开\n\n  \n保存")
            XCTAssertNil(batch.merge(["打开"]))
            XCTAssertNil(batch.merge(["打开", " "]))
            XCTAssertNil(batch.merge(["打开", "保存", "关闭"]))
        }
    }

    func testSplitsLongLinesWithoutBreakingGraphemesOrLosingWhitespace() async throws {
        let sample = "a  b c 👩🏽‍💻看见了🇵🇹\n\n" + String(repeating: "café 西湖 🥐 ", count: 10) + " done"
        let result = try await LineBatch(text: sample).translated(maxBytes: 22, maxLines: 2) { lines in
            XCTAssertLessThanOrEqual(lines.count, 2)
            XCTAssertLessThanOrEqual(lines.joined(separator: "\n").utf8.count, 22)
            return lines
        }
        XCTAssertEqual(result, sample)
    }

    func testBatchLineLimitAndPartialResponse() async throws {
        var calls = [[String]]()
        let result = try await LineBatch(text: "A\nB\nC\n\nD\nE").translated(maxBytes: 100, maxLines: 2) { lines in
            calls.append(lines)
            return lines.map { $0.lowercased() }
        }
        XCTAssertEqual(calls, [["A", "B"], ["C", "D"], ["E"]])
        XCTAssertEqual(result, "a\nb\nc\n\nd\ne")
        do {
            _ = try await LineBatch(text: "A\nB").translated(maxBytes: 50, maxLines: 2) { _ in ["A"] }
            XCTFail("Ill-formed responses must fail the whole batch")
        } catch AppError.emptyTranslation {}
    }

    func testOverlongGraphemeDoesNotLoop() async throws {
        do {
            _ = try await LineBatch(text: "👩🏽‍💻").translated(maxBytes: 4, maxLines: 1) { _ in
                XCTFail("An indivisible character cannot be split safely")
                return []
            }
            XCTFail()
        } catch AppError.textTooLong {}
    }

    func testGoogleFormDoesNotLosePlusOrMoveSourceToURL() throws {
        let provider = GoogleProvider(targetLanguage: "简体中文")
        let request = try provider.request(lines: ["C++", "Save & Close", "a?=b#42"])
        XCTAssertEqual(request.httpMethod, "POST")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "translate.googleapis.com")
        XCTAssertFalse(url.absoluteString.contains("Save"))
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertFalse(body.contains("+"))
        XCTAssertEqual(body.removingPercentEncoding, "q=C++\nSave & Close\na?=b#42")
        let payload = Data(#"{"sentences":[{"trans":"第一句。"},{"trans":"第二句。\n"},{"trans":"C++"}]}"#.utf8)
        XCTAssertEqual(try GoogleProvider.decode(payload), ["第一句。第二句。", "C++"])
        XCTAssertThrowsError(try GoogleProvider.decode(Data("{}".utf8)))
    }

    func testCloudRequestPayloads() throws {
        let lines = ["Save & Close", "C++"]
        let azure = CloudProvider(service: .azure(region: "global"), targetLanguage: "繁體中文", access: "")
        let request = try azure.payload(lines: lines)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.host, "api.cognitive.microsofttranslator.com")
        XCTAssertTrue(request.url?.query?.contains("to=zh-Hant") == true)
        let body = try JSONDecoder().decode([[String: String]].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body.compactMap { $0["Text"] }, lines)
        let invalid = CloudProvider(service: .azure(region: "wrong area"), targetLanguage: "English", access: "")
        XCTAssertThrowsError(try invalid.payload(lines: lines))

        let cases: [(CloudProvider.Service, String, String, String, String)] = [
            (.googleCloud, "translation.googleapis.com", "q", "target", "zh-CN"),
            (.deepL(pro: false), "api-free.deepl.com", "text", "target_lang", "ZH-HANS"),
            (.deepL(pro: true), "api.deepl.com", "text", "target_lang", "ZH-HANS")
        ]
        for (service, host, input, lang, expected) in cases {
            let cloud = CloudProvider(service: service, targetLanguage: "简体中文", access: "")
            let payload = try cloud.payload(lines: lines)
            XCTAssertEqual(payload.url?.scheme, "https")
            XCTAssertEqual(payload.url?.host, host)
            XCTAssertEqual(payload.httpMethod, "POST")
            XCTAssertNil(payload.url?.query)
            let data = try XCTUnwrap(payload.httpBody)
            let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(decoded[input] as? [String], lines)
            XCTAssertEqual(decoded[lang] as? String, expected)
            XCTAssertThrowsError(try cloud.payload(lines: Array(repeating: "A", count: cloud.maxLines + 1)))
        }
    }

    func testCloudDecodersAndEmptyAccess() throws {
        let cases: [(CloudProvider.Service, TranslationProviderID, String)] = [
            (.azure(region: "global"), .azure, #"[{"translations":[{"text":"一"}]},{"translations":[{"text":"二"}]}]"#),
            (.googleCloud, .googleCloud, #"{"data":{"translations":[{"translatedText":"一"},{"translatedText":"二"}]}}"#),
            (.deepL(pro: false), .deepL, #"{"translations":[{"text":"一"},{"text":"二"}]}"#)
        ]
        for (service, id, payload) in cases {
            let provider = CloudProvider(service: service, targetLanguage: "简体中文", access: "")
            XCTAssertEqual(provider.id, id)
            XCTAssertEqual(try provider.decode(Data(payload.utf8)), ["一", "二"])
            XCTAssertThrowsError(try provider.decode(Data("{}".utf8)))
            XCTAssertThrowsError(try provider.request(lines: ["Read"]))
        }
        XCTAssertThrowsError(try TextTranslations.decode(Data(#"[{"translations":[]}]"#.utf8)))
        XCTAssertEqual(LanguageCode.withScript("zh-CN"), "zh-Hans")
        XCTAssertEqual(LanguageCode.withScript("zh-TW"), "zh-Hant")
        for language in TargetLanguagePreset.all {
            XCTAssertNotNil(LanguageCode.bcp47(from: language))
        }
    }
}
