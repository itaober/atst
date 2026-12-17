import Foundation

struct OpenAICompatibleClient {
    let configuration: AppConfiguration
    var session = OpenAICompatibleClient.defaultSession

    private static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: TranslationHTTP(), delegateQueue: nil)
    }()

    static func endpoint(for baseURL: String) -> URL? {
        let base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, base.utf8.count <= 2048,
              var components = URLComponents(string: base, encodingInvalidCharacters: false),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.port.map({ (1...65535).contains($0) }) ?? true,
              !components.path.split(separator: "/").contains(".."),
              !components.path.contains("\\"),
              components.path.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let local = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
        guard scheme == "https" || (scheme == "http" && local) else { return nil }
        var path = components.percentEncodedPath
        while path.last == "/" { path.removeLast() }
        if !path.hasSuffix("/chat/completions") { path += "/chat/completions" }
        components.percentEncodedPath = path
        return components.url
    }

    static func prewarm(configuration: AppConfiguration) {
        guard let url = configuration.chatCompletionsURL else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 5
        defaultSession.dataTask(with: request) { _, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            AppLogger.log("AI prewarm status=\(status)")
        }.resume()
    }

    func stream(
        model: String,
        messages: [ChatMessage],
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let request = try makeRequest(model: model, messages: messages)
        let started = Date()
        do {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse else { throw AppError.aiUnavailable }
            AppLogger.log("AI response status=\(http.statusCode) connectMs=\(Int(Date().timeIntervalSince(started) * 1000))")
            guard (200..<300).contains(http.statusCode) else {
                if (300..<400).contains(http.statusCode) { throw AppError.invalidAIBaseURL }
                if [400, 422].contains(http.statusCode), messages.contains(where: \.hasImage) {
                    var data = Data()
                    for try await byte in bytes.prefix(16_384) { data.append(byte) }
                    if Self.imageRejected(data) { throw AppError.visionModelUnsupported }
                }
                throw AppError.aiRequestFailed(http.statusCode)
            }

            var stream = ChatCompletionStream()
            var pending = ""
            var lastPreview: ContinuousClock.Instant?
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if let delta = try stream.consume(line) {
                    pending += delta
                    if lastPreview.map({ $0.duration(to: .now) >= .milliseconds(32) }) ?? true {
                        await onDelta(pending)
                        pending = ""
                        lastPreview = .now
                    }
                }
                if stream.done { break }
            }
            try Task.checkCancellation()
            let result = try stream.result()
            if !pending.isEmpty { await onDelta(pending) }
            AppLogger.log("AI complete totalMs=\(Int(Date().timeIntervalSince(started) * 1000)) chars=\(result.count)")
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AppError {
            throw error
        } catch let error as URLError {
            if Task.isCancelled || error.code == .cancelled { throw CancellationError() }
            throw error.code == .timedOut ? AppError.aiTimedOut : AppError.aiUnavailable
        } catch {
            try Task.checkCancellation()
            throw AppError.aiUnavailable
        }
    }

    static func imageRejected(_ data: Data) -> Bool {
        struct Body: Decodable {
            struct Detail: Decodable {
                let code: String?
                let message: String?
            }
            let error: Detail
        }
        guard let error = try? JSONDecoder().decode(Body.self, from: data).error else { return false }
        if ["unsupported_image_input", "model_does_not_support_images"].contains(error.code) { return true }
        let message = error.message?.lowercased() ?? ""
        return ["does not support image", "image input is not supported", "only supported by certain models"]
            .contains { message.contains($0) && message.contains("image") }
    }

    private func makeRequest(model: String, messages: [ChatMessage]) throws -> URLRequest {
        guard let url = configuration.chatCompletionsURL else { throw AppError.invalidAIBaseURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = min(300, max(1, configuration.timeoutSeconds))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let authorization = configuration.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !authorization.isEmpty {
            guard authorization.utf8.count <= 8192,
                  authorization.rangeOfCharacter(from: .controlCharacters) == nil else { throw AppError.invalidAIConfiguration }
            request.setValue("Bearer " + authorization, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(
            ChatCompletionRequest(model: model, messages: messages, temperature: 0.2, stream: true)
        )
        return request
    }
}

struct ChatCompletionStream {
    private(set) var done = false
    private var stopped = false
    private var text = ""

    mutating func consume(_ line: String) throws -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "event: error" { throw interrupted("error event") }
        guard !done, trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" {
            done = true
            return nil
        }
        guard let chunk = try? JSONDecoder().decode(Chunk.self, from: Data(payload.utf8)) else {
            if payload.contains(#""error""#) { throw interrupted("error payload") }
            AppLogger.note("AI stream rejected: unreadable chunk")
            throw AppError.aiReplyMalformed
        }
        guard let choice = chunk.choices.first else { return nil }
        guard choice.delta?.refusal?.isEmpty != false else {
            AppLogger.note("AI stream rejected: refusal")
            throw AppError.aiReplyRefused
        }
        guard !stopped, choice.delta != nil || choice.finishReason != nil else {
            AppLogger.note("AI stream rejected: chunk after stop")
            throw AppError.aiReplyMalformed
        }
        if let reason = choice.finishReason {
            switch reason {
            case "stop": stopped = true
            case "length":
                AppLogger.note("AI stream rejected: finish_reason=length")
                throw AppError.aiReplyTooLong
            case "content_filter":
                AppLogger.note("AI stream rejected: finish_reason=content_filter")
                throw AppError.aiReplyRefused
            case "insufficient_system_resource": throw interrupted("finish_reason=insufficient_system_resource")
            default: throw interrupted("finish_reason=other")
            }
        }
        guard let delta = choice.delta?.content, !delta.isEmpty else { return nil }
        guard text.utf8.count + delta.utf8.count <= 1_048_576 else {
            AppLogger.note("AI stream rejected: reply over 1 MB")
            throw AppError.aiReplyTooLong
        }
        text += delta
        return delta
    }

    func result() throws -> String {
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard done || stopped else { throw interrupted("ended before completion") }
        guard !result.isEmpty else { throw AppError.emptyTranslation }
        return result
    }

    private func interrupted(_ reason: String) -> AppError {
        AppLogger.note("AI stream rejected: \(reason)")
        return .aiReplyInterrupted
    }

    private struct Chunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
                let refusal: String?
            }
            let delta: Delta?
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case delta
                case finishReason = "finish_reason"
            }
        }
        let choices: [Choice]
    }
}

private extension ChatMessage {
    var hasImage: Bool {
        guard case .parts(let parts) = content else { return false }
        return parts.contains { part in
            if case .imageURL = part { return true }
            return false
        }
    }
}

struct ChatMessage: Encodable {
    var role: String
    var content: ChatContent

    static func text(role: String, content: String) -> ChatMessage {
        ChatMessage(role: role, content: .text(content))
    }

    static func parts(role: String, parts: [ChatContentPart]) -> ChatMessage {
        ChatMessage(role: role, content: .parts(parts))
    }
}

enum ChatContent: Encodable {
    case text(String)
    case parts([ChatContentPart])

    func encode(to encoder: Encoder) throws {
        switch self {
        case .text(let text):
            var container = encoder.singleValueContainer()
            try container.encode(text)
        case .parts(let parts):
            var container = encoder.singleValueContainer()
            try container.encode(parts)
        }
    }
}

enum ChatContentPart: Encodable {
    case text(String)
    case imageURL(String)

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let text):
            try container.encode("text", forKey: .type)
            try container.encode(text, forKey: .text)
        case .imageURL(let url):
            try container.encode("image_url", forKey: .type)
            try container.encode(ImageURLContent(url: url), forKey: .imageURL)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case text
        case imageURL = "image_url"
    }
}

private struct ImageURLContent: Encodable {
    var url: String
}

private struct ChatCompletionRequest: Encodable {
    var model: String
    var messages: [ChatMessage]
    var temperature: Double
    var stream: Bool
}
