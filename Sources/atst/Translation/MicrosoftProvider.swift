import Foundation

struct MicrosoftProvider: OnlineTranslation {
    let id = TranslationProviderID.microsoft
    let displayName = "Microsoft"
    var sourceLanguage: String? = nil
    let targetLanguage: String
    let maxLines = 100
    let maxBytes = 8_000

    func translate(lines: [String]) async throws -> [String] {
        let data = try await fetch(request(lines: lines))
        return try TextTranslations.decode(data)
    }

    func request(lines: [String]) throws -> URLRequest {
        guard let language = LanguageCode.bcp47(from: targetLanguage) else { throw invalidResponse }
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "edge.microsoft.com"
        endpoint.path = "/translate/translatetext"
        endpoint.queryItems = [
            .init(name: "to", value: LanguageCode.withScript(language)),
            .init(name: "isEnterpriseClient", value: "false")
        ]
        if let source = sourceLanguage.flatMap(LanguageCode.bcp47) {
            endpoint.queryItems?.append(.init(name: "from", value: LanguageCode.withScript(source)))
        }
        guard let url = endpoint.url else { throw invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(lines)
        return request
    }
}
