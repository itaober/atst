import Foundation

struct GoogleProvider: OnlineTranslation {
    let id = TranslationProviderID.google
    let displayName = "Google"
    var sourceLanguage: String? = nil
    let targetLanguage: String
    let maxBytes = 4_000
    let maxLines = 100

    func translate(lines: [String]) async throws -> [String] {
        let data = try await fetch(request(lines: lines))
        return try Self.decode(data)
    }

    func request(lines: [String]) throws -> URLRequest {
        guard let code = LanguageCode.bcp47(from: targetLanguage) else { throw invalidResponse }
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "translate.googleapis.com"
        endpoint.path = "/translate_a/t"
        endpoint.queryItems = [
            .init(name: "client", value: "gtx"),
            .init(name: "sl", value: sourceLanguage.flatMap(LanguageCode.bcp47) ?? "auto"),
            .init(name: "tl", value: code)
        ]
        guard let url = endpoint.url else { throw invalidResponse }
        var form = URLComponents()
        form.queryItems = lines.map { URLQueryItem(name: "q", value: $0) }
        guard let body = form.percentEncodedQuery else { throw invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.replacingOccurrences(of: "+", with: "%2B").utf8)
        return request
    }

    static func decode(_ data: Data) throws -> [String] {
        try JSONDecoder().decode([Row].self, from: data).map(\.translation)
    }

    /// `["译文", "en"]` when the source is detected, plain `"译文"` when it is given.
    private struct Row: Decodable {
        let translation: String

        init(from decoder: Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                translation = text
                return
            }
            guard let text = try decoder.singleValueContainer().decode([String].self).first else {
                throw AppError.emptyTranslation
            }
            translation = text
        }
    }
}
