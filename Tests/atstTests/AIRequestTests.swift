import XCTest
@testable import atst

final class AIRequestTests: XCTestCase {
    private let message = ChatMessage.text(role: "user", content: "Hello")

    @MainActor func testPreviewDeltasAddUpToTheCompleteResponse() async throws {
        let client = makeClient("success")
        defer { client.session.invalidateAndCancel() }
        var preview = ""
        let raw = try await client.stream(model: "example", messages: [message]) { preview += $0 }
        XCTAssertEqual(preview, raw)
        XCTAssertEqual(try TranslationOutputParser.parseFinal(raw).result, "你好")
    }

    func testEmptyStreamAndInterruptedStreamAreFailures() async {
        for path in ["empty", "interrupted"] {
            let client = makeClient(path)
            defer { client.session.invalidateAndCancel() }
            do {
                _ = try await client.stream(model: "example", messages: [message]) { _ in }
                XCTFail("Incomplete stream reported success")
            } catch AppError.emptyTranslation {
                XCTAssertEqual(path, "empty")
            } catch AppError.aiReplyInterrupted {
                XCTAssertEqual(path, "interrupted")
            } catch {
                XCTFail("Unexpected failure for \(path)")
            }
        }
    }

    func testImageFailureDistinguishesAccessAndModelSupport() async {
        let image = ChatMessage.parts(role: "user", parts: [.imageURL("data:image/png;base64,")])
        for path in ["access", "unsupported"] {
            let client = makeClient(path)
            defer { client.session.invalidateAndCancel() }
            do {
                _ = try await client.stream(model: "example", messages: [image]) { _ in }
                XCTFail("Request should have failed")
            } catch AppError.visionModelUnsupported {
                XCTAssertEqual(path, "unsupported")
            } catch AppError.aiRequestFailed(let status) {
                XCTAssertEqual(path, "access")
                XCTAssertEqual(status, 401)
            } catch {
                XCTFail("Unexpected request failure")
            }
        }
    }

    private func makeClient(_ path: String) -> OpenAICompatibleClient {
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [MockCompletion.self]
        var config = AppConfiguration.defaultConfig
        config.baseURL = "https://translation.invalid/" + path
        return OpenAICompatibleClient(configuration: config, session: URLSession(configuration: session))
    }
}

private final class MockCompletion: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let status: Int
        let response: String
        switch url.pathComponents.dropFirst().first {
        case "access":
            status = 401
            response = #"{"error":{"message":"Access denied"}}"#
        case "unsupported":
            status = 400
            response = #"{"error":{"code":"unsupported_image_input"}}"#
        case "empty":
            status = 200
            response = "data: [DONE]\n\n"
        case "interrupted":
            status = 200
            response = "data: {\"choices\":[{\"delta\":{\"content\":\"Half\"}}]}\n\n"
        default:
            status = 200
            response = """
            data: {"choices":[{"delta":{"content":"<atst-result><atst-item>"}}]}

            data: {"choices":[{"delta":{"content":"你好"}}]}

            data: {"choices":[{"delta":{"content":"</atst-item></atst-result>"},"finish_reason":"stop"}]}

            data: [DONE]

            """
        }
        guard let http = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else { return }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(response.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
