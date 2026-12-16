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
        endpoint.path = "/translate_a/single"
        endpoint.queryItems = [
            .init(name: "client", value: "gtx"), .init(name: "sl", value: "auto"),
            .init(name: "tl", value: code), .init(name: "dt", value: "t"), .init(name: "dj", value: "1")
        ]
        guard let url = endpoint.url else { throw invalidResponse }
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "q", value: lines.joined(separator: "\n"))]
        let encoded = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = encoded?.data(using: .utf8)
        return request
    }

    static func decode(_ data: Data) throws -> [String] {
        struct Response: Decodable {
            struct Sentence: Decodable { let trans: String }
            let sentences: [Sentence]
        }
        let content = try JSONDecoder().decode(Response.self, from: data).sentences.map(\.trans).joined()
        return content.trimmingCharacters(in: .newlines)
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
    }
}
