import Foundation

struct GoogleProvider: OnlineTranslation {
    let id = TranslationProviderID.google
    let displayName = "Google"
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
            .init(name: "client", value: "gtx"), .init(name: "sl", value: "auto"),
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
        try JSONDecoder().decode([[String]].self, from: data).map { row in
            guard let translation = row.first else { throw AppError.emptyTranslation }
            return translation
        }
    }
}
