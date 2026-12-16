import Foundation

struct MicrosoftProvider: OnlineTranslation {
    let id: TranslationProviderID = .microsoft
    let displayName: String = "Microsoft"
    let modelHint: String? = nil
    let targetLanguage: String

    private let authEndpoint = URL(string: "https://edge.microsoft.com/translate/auth")!
    private let translateBase = "https://api-edge.cognitive.microsofttranslator.com/translate"

    let maxLines = 100
    let maxBytes = 8_000

    func translate(lines: [String]) async throws -> [String] {
        guard let language = LanguageCode.bcp47(from: targetLanguage) else { throw invalidResponse }
        let toCode = LanguageCode.withScript(language)
        do {
            return try await translateOnce(lines: lines, target: toCode, forceRefresh: false)
        } catch let error as MicrosoftAuthError where error == .unauthorized {
            AppLogger.log("microsoft 401, retrying with fresh token")
            return try await translateOnce(lines: lines, target: toCode, forceRefresh: true)
        }
    }

    private func translateOnce(lines: [String], target: String, forceRefresh: Bool) async throws -> [String] {
        let token: String
        do {
            token = try await MicrosoftAuthToken.shared.token(forceRefresh: forceRefresh)
        } catch {
            throw AppError.providerUnavailable(name: "Microsoft", detail: L.pick("Try again later.", "请稍后重试。"))
        }

        var components = URLComponents(string: translateBase)!
        components.queryItems = [
            URLQueryItem(name: "from", value: ""),
            URLQueryItem(name: "to", value: target),
            URLQueryItem(name: "api-version", value: "3.0"),
            URLQueryItem(name: "textType", value: "plain")
        ]
        guard let url = components.url else {
            throw invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(token, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: lines.map { ["Text": $0] },
            options: []
        )

        let started = Date()
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await TranslationHTTP.session.data(for: request)
        } catch let urlError as URLError {
            if urlError.code == .cancelled { throw CancellationError() }
            throw AppError.providerUnavailable(name: displayName, detail: L.pick("Check your connection and try again.", "请检查网络后重试。"))
        }
        guard let http = response as? HTTPURLResponse else {
            throw invalidResponse
        }
        let latency = Int(Date().timeIntervalSince(started) * 1000)
        AppLogger.log("microsoft translate status=\(http.statusCode) bytes=\(data.count) latencyMs=\(latency)")

        if http.statusCode == 401 { throw MicrosoftAuthError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            throw AppError.providerRequestFailed(name: displayName, detail: "HTTP \(http.statusCode)")
        }
        guard !data.isEmpty, data.count < 4_000_000 else { throw invalidResponse }
        return try TextTranslations.decode(data)
    }
}

enum MicrosoftAuthError: Error, Equatable {
    case unauthorized
    case fetchFailed(String)
}

/// Caches the Edge-translate JWT and refreshes lazily. Tokens are short
/// (typically 10 min). We parse the `exp` claim to drive refresh; if parsing
/// fails (token shape changed), we assume a conservative 8-minute lifetime.
actor MicrosoftAuthToken {
    static let shared = MicrosoftAuthToken()

    private var cachedToken: String?
    private var expiresAt: Date?
    /// Refresh if we're within this window of expiry — buys us a safety
    /// margin for clock skew and round-trip latency.
    private let refreshBuffer: TimeInterval = 30
    /// Fallback lifetime when we can't parse the JWT exp claim.
    private let fallbackLifetime: TimeInterval = 8 * 60

    func token(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh,
           let cached = cachedToken,
           let expiry = expiresAt,
           expiry.timeIntervalSinceNow > refreshBuffer {
            return cached
        }
        return try await fetchToken()
    }

    private func fetchToken() async throws -> String {
        var request = URLRequest(url: URL(string: "https://edge.microsoft.com/translate/auth")!)
        request.timeoutInterval = 10
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await TranslationHTTP.session.data(for: request)
        } catch {
            throw MicrosoftAuthError.fetchFailed(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            throw MicrosoftAuthError.fetchFailed("auth endpoint returned no token")
        }
        cachedToken = token
        expiresAt = Self.extractExpiry(from: token) ?? Date().addingTimeInterval(fallbackLifetime)
        AppLogger.log("microsoft token fetched, expiresAt=\(expiresAt?.timeIntervalSinceNow ?? -1)s")
        return token
    }

    /// Decode the base64url-encoded payload of a JWT and pull the `exp` claim.
    /// Returns nil when the input isn't a JWT, the payload isn't valid JSON,
    /// or `exp` is missing — caller falls back to a conservative lifetime.
    private static func extractExpiry(from jwt: String) -> Date? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any],
              let exp = json["exp"] as? Double else {
            return nil
        }
        return Date(timeIntervalSince1970: exp)
    }
}
