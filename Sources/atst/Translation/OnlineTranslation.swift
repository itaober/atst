import Foundation

protocol OnlineTranslation: TranslationProvider {
    var maxBytes: Int { get }
    var maxLines: Int { get }
    func translate(lines: [String]) async throws -> [String]
}

extension OnlineTranslation {
    var modelHint: String? { nil }

    func translate(text: String) -> AsyncThrowingStream<TranslationProviderEmission, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard text.utf8.count <= TranslationInput.maxBytes else { throw AppError.textTooLong }
                    let result = try await LineBatch(text: text).translated(
                        maxBytes: maxBytes, maxLines: maxLines, send: translate(lines:)
                    )
                    try Task.checkCancellation()
                    let output = TranslationOutput(
                        result: result, items: [result],
                        untranslatable: result == text.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                    continuation.yield(TranslationProviderEmission(output: output, raw: result, isFinal: true))
                    continuation.finish()
                } catch is DecodingError {
                    continuation.finish(throwing: invalidResponse)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    var invalidResponse: AppError {
        .providerRequestFailed(name: displayName, detail: L.pick("Incomplete response. Try again.", "译文不完整，请重试。"))
    }

    func fetch(_ request: URLRequest, using session: URLSession = TranslationHTTP.session) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw invalidResponse }
            guard (200..<300).contains(http.statusCode) else {
                let message: String
                switch http.statusCode {
                case 401, 403:
                    message = L.pick("Access denied. Check the service settings.", "访问被拒绝，请检查翻译服务设置。")
                case 429, 456:
                    message = L.pick("Rate or usage limit reached. Try later.", "请求过多或额度已用完，请稍后重试。")
                case 413: throw AppError.textTooLong
                default:
                    message = L.pick("Service error. Try again later.", "服务异常，请稍后重试。")
                }
                throw AppError.providerRequestFailed(name: displayName, detail: "\(message) (HTTP \(http.statusCode))")
            }
            guard !data.isEmpty, data.count < 4_000_000 else { throw invalidResponse }
            return data
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw AppError.providerUnavailable(name: displayName, detail: L.pick(
                "Check your connection and try again.", "请检查网络后重试。"
            ))
        }
    }
}

final class TranslationHTTP: NSObject, URLSessionTaskDelegate {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 40
        return URLSession(configuration: config, delegate: TranslationHTTP(), delegateQueue: nil)
    }()

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
