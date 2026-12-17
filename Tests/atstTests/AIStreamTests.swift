import XCTest
@testable import atst

final class AIStreamTests: XCTestCase {
    private let valid = #"data: {"choices":[{"delta":{"content":"<atst-result><atst-item>你好</atst-item></atst-result>"}}]}"#

    func testStreamRequiresCompletionButSupportsBothCommonTerminators() throws {
        var stream = ChatCompletionStream()
        XCTAssertNil(try stream.consume(": heartbeat"))
        XCTAssertNil(try stream.consume(#"data: {"choices":[{"delta":{"role":"assistant"}}]}"#))
        XCTAssertNotNil(try stream.consume(valid))
        XCTAssertThrowsError(try stream.result())
        var stopOnly = stream
        XCTAssertNil(try stopOnly.consume(#"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#))
        XCTAssertNil(try stopOnly.consume(#"data: {"choices":[]}"#))
        XCTAssertNil(try stream.consume("data: [DONE]"))
        XCTAssertEqual(try stream.result(), try stopOnly.result())
        XCTAssertEqual(try TranslationOutputParser.parseFinal(stream.result()).items, ["你好"])
    }

    func testStreamRejectsTruncationAndMalformedDataEvenAfterValidContent() throws {
        let failures: [(String, AppError)] = [
            (#"data: {"choices":[{"delta":{},"finish_reason":"length"}]}"#, .aiReplyTooLong),
            (#"data: {"choices":[{"delta":{},"finish_reason":"content_filter"}]}"#, .aiReplyRefused),
            (#"data: {"choices":[{"delta":{},"finish_reason":"insufficient_system_resource"}]}"#, .aiReplyInterrupted),
            (#"data: {"error":{"message":"unexpected"}}"#, .aiReplyInterrupted),
            (#"data: {"choices":[{"delta":{"refusal":"cannot answer"}}]}"#, .aiReplyRefused),
            ("data: {", .aiReplyMalformed), ("event: error", .aiReplyInterrupted)
        ]
        for (failure, expected) in failures {
            var stream = ChatCompletionStream()
            _ = try stream.consume(valid)
            XCTAssertThrowsError(try stream.consume(failure)) {
                XCTAssertEqual(($0 as? AppError)?.errorDescription, expected.errorDescription, failure)
            }
        }
        var empty = ChatCompletionStream()
        _ = try empty.consume("data: [DONE]")
        XCTAssertThrowsError(try empty.result())
    }

    func testEndpointNormalizesBasePathsAndRejectsInvalidAddresses() {
        let valid = [
            "https://example.org/v1/": "https://example.org/v1/chat/completions",
            "https://example.org/v1/chat/completions/": "https://example.org/v1/chat/completions",
            "http://localhost:11434/v1": "http://localhost:11434/v1/chat/completions",
            "http://127.0.0.1": "http://127.0.0.1/chat/completions",
            "http://[::1]:8080": "http://[::1]:8080/chat/completions"
        ]
        for (input, expected) in valid {
            XCTAssertEqual(OpenAICompatibleClient.endpoint(for: input)?.absoluteString, expected)
        }
        for input in ["", "file:///tmp", "https://", "http://example.org", "http://localhost.example.org",
                      "https://example.org:65536/v1", "https://example.org/../v1", "https://example.org/?q=test",
                      "https://example.org/#part", "https://example.org/%2e%2e/test"] {
            XCTAssertNil(OpenAICompatibleClient.endpoint(for: input), input)
        }
    }

    func testImageSupportIsNotGuessedFromAnEmptyOrUnrelatedError() {
        XCTAssertFalse(OpenAICompatibleClient.imageRejected(Data()))
        XCTAssertFalse(OpenAICompatibleClient.imageRejected(Data(#"{"error":{"message":"image too large"}}"#.utf8)))
        XCTAssertTrue(OpenAICompatibleClient.imageRejected(Data(#"{"error":{"message":"This model does not support image input."}}"#.utf8)))
    }
}
