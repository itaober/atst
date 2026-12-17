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

    func testGooglePostsOneFormFieldPerLine() throws {
        let provider = GoogleProvider(targetLanguage: "简体中文")
        let lines = ["C++ & C#", "a=b?\n换行 👩🏽‍💻", "C++ & C#"]
        let request = try provider.request(lines: lines)
        XCTAssertEqual(request.httpMethod, "POST")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "translate.googleapis.com")
        XCTAssertEqual(url.path, "/translate_a/t")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, [
            .init(name: "client", value: "gtx"), .init(name: "sl", value: "auto"), .init(name: "tl", value: "zh-CN")
        ])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded; charset=utf-8")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        var form = URLComponents()
        form.percentEncodedQuery = body.replacingOccurrences(of: "+", with: "%20")
        XCTAssertEqual(form.queryItems, lines.map { URLQueryItem(name: "q", value: $0) })
    }

    func testGoogleDecodesEachTranslationAndRejectsMalformedRows() throws {
        let payload = Data(#"[["第一句。\n第二句。","en"],["C++","fr"]]"#.utf8)
        XCTAssertEqual(try GoogleProvider.decode(payload), ["第一句。\n第二句。", "C++"])
        XCTAssertThrowsError(try GoogleProvider.decode(Data(#"[["甲","en"],[],["丙","en"]]"#.utf8)))
        XCTAssertThrowsError(try GoogleProvider.decode(Data("{}".utf8)))
    }

    func testMicrosoftPostsAnOrderedArrayToTheScriptSpecificTarget() throws {
        let lines = ["C++ & C#", "a=b?\n换行 👩🏽‍💻", "C++ & C#"]
        for (language, code) in [("简体中文", "zh-Hans"), ("繁体中文", "zh-Hant"), ("Japanese", "ja")] {
            let request = try MicrosoftProvider(targetLanguage: language).request(lines: lines)
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(url.host, "edge.microsoft.com")
            XCTAssertEqual(url.path, "/translate/translatetext")
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, [
                .init(name: "to", value: code), .init(name: "isEnterpriseClient", value: "false")
            ])
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertEqual(try JSONDecoder().decode([String].self, from: XCTUnwrap(request.httpBody)), lines)
        }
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

    func testChosenSourceLanguageReachesEveryService() throws {
        func query(_ request: URLRequest, _ name: String) -> String? {
            request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                .queryItems?.first { $0.name == name }?.value
        }
        func body(_ request: URLRequest) throws -> [String: Any]? {
            try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
        }
        func cloud(_ service: CloudProvider.Service) throws -> URLRequest {
            try CloudProvider(service: service, sourceLanguage: "zh", targetLanguage: "English", access: "").payload(lines: ["行"])
        }
        XCTAssertEqual(query(try GoogleProvider(sourceLanguage: "fr", targetLanguage: "English").request(lines: ["chat"]), "sl"), "fr")
        XCTAssertEqual(try GoogleProvider.decode(Data(#"["cat"]"#.utf8)), ["cat"])
        XCTAssertEqual(query(try MicrosoftProvider(sourceLanguage: "zh", targetLanguage: "English").request(lines: ["行"]), "from"), "zh-Hans")
        XCTAssertNil(query(try MicrosoftProvider(targetLanguage: "English").request(lines: ["行"]), "from"))
        XCTAssertEqual(query(try cloud(.azure(region: "")), "from"), "zh-Hans")
        XCTAssertEqual(try body(cloud(.googleCloud))?["source"] as? String, "zh-CN")
        XCTAssertEqual(try body(cloud(.deepL(pro: false)))?["source_lang"] as? String, "ZH")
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
