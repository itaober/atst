import Foundation

struct CloudProvider: OnlineTranslation {
    enum Service {
        case azure(region: String)
        case googleCloud
        case deepL(pro: Bool)
    }

    let service: Service
    var sourceLanguage: String? = nil
    let targetLanguage: String
    let access: String

    var id: TranslationProviderID {
        switch service {
        case .azure: return .azure
        case .googleCloud: return .googleCloud
        case .deepL: return .deepL
        }
    }

    var displayName: String {
        switch service {
        case .azure: return "Azure"
        case .googleCloud: return "Google Cloud"
        case .deepL: return "DeepL"
        }
    }

    var maxLines: Int {
        switch service {
        case .azure: return 1_000
        case .googleCloud: return 128
        case .deepL: return 50
        }
    }

    var maxBytes: Int {
        switch service {
        case .azure: return 50_000
        case .googleCloud: return 12_000
        case .deepL: return 20_000
        }
    }

    func translate(lines: [String]) async throws -> [String] {
        let data = try await fetch(request(lines: lines))
        return try decode(data)
    }

    func request(lines: [String]) throws -> URLRequest {
        let value = access.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 1024,
              value.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw AppError.providerRequestFailed(
                name: displayName, detail: L.pick("Configure this service in Online Translation.", "请在「在线翻译」中配置此服务。")
            )
        }
        var request = try payload(lines: lines)
        switch service {
        case .azure:
            request.setValue(value, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        case .googleCloud:
            request.setValue(value, forHTTPHeaderField: "X-Goog-Api-Key")
        case .deepL:
            request.setValue("DeepL-Auth-Key \(value)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    func payload(lines: [String]) throws -> URLRequest {
        guard !lines.isEmpty, lines.count <= maxLines, lines.joined(separator: "\n").utf8.count <= maxBytes else {
            throw AppError.textTooLong
        }
        guard let code = LanguageCode.bcp47(from: targetLanguage) else { throw invalidResponse }
        let source = sourceLanguage.flatMap(LanguageCode.bcp47)
        var request: URLRequest
        switch service {
        case .azure(let region):
            var components = URLComponents()
            components.scheme = "https"
            components.host = "api.cognitive.microsofttranslator.com"
            components.path = "/translate"
            components.queryItems = [
                .init(name: "api-version", value: "3.0"),
                .init(name: "to", value: LanguageCode.withScript(code))
            ]
            if let source {
                components.queryItems?.append(.init(name: "from", value: LanguageCode.withScript(source)))
            }
            guard let url = components.url else { throw AppError.invalidAzureConfiguration }
            request = URLRequest(url: url)
            let area = region.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !area.isEmpty && area != "global" {
                guard area.utf8.count <= 64, area.utf8.allSatisfy({
                    (97...122).contains($0) || (48...57).contains($0) || $0 == 45
                }) else { throw AppError.invalidAzureConfiguration }
                request.setValue(area, forHTTPHeaderField: "Ocp-Apim-Subscription-Region")
            }
            request.httpBody = try JSONEncoder().encode(lines.map { ["Text": $0] })
        case .googleCloud:
            request = URLRequest(url: URL(string: "https://translation.googleapis.com/language/translate/v2")!)
            var body: [String: Any] = ["q": lines, "target": code, "format": "text"]
            body["source"] = source
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        case .deepL(let pro):
            let url = pro ? "https://api.deepl.com/v2/translate" : "https://api-free.deepl.com/v2/translate"
            request = URLRequest(url: URL(string: url)!)
            var body: [String: Any] = ["text": lines, "target_lang": LanguageCode.withScript(code).uppercased()]
            body["source_lang"] = source.map { LanguageDetector.primary($0).uppercased() }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        request.httpMethod = "POST"
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        return request
    }

    func decode(_ data: Data) throws -> [String] {
        let decoder = JSONDecoder()
        switch service {
        case .azure:
            return try TextTranslations.decode(data)
        case .googleCloud:
            struct GoogleResponse: Decodable {
                struct Payload: Decodable {
                    struct Item: Decodable { let translatedText: String }
                    let translations: [Item]
                }
                let data: Payload
            }
            return try decoder.decode(GoogleResponse.self, from: data).data.translations.map(\.translatedText)
        case .deepL:
            return try decoder.decode(TextTranslations.self, from: data).translations.map(\.text)
        }
    }
}

struct TextTranslations: Decodable {
    struct Item: Decodable { let text: String }
    let translations: [Item]

    static func decode(_ data: Data) throws -> [String] {
        try JSONDecoder().decode([Self].self, from: data).map {
            guard let value = $0.translations.first?.text else { throw AppError.emptyTranslation }
            return value
        }
    }
}
