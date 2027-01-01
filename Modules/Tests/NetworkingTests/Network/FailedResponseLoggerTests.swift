import Foundation
import Synchronization
import Testing
@testable import NetworkingCore

struct FailedResponseLoggerTests {
    private let request: URLRequest

    init() throws {
        request = URLRequest(url: try #require(URL(string: "https://example.com/wp-json/wc/v3/orders?search=private-name")))
    }

    @Test func log_when_response_is_page_then_has_masked_excerpt_and_request() async throws {
        // Given
        let page = "<html><head><title>Just a moment...</title></head><body><p>Contact admin@example.com</p></body></html>"
        let error = NetworkError.unacceptableStatusCode(statusCode: 403, response: Data(page.utf8))

        // When
        let messages = await loggedMessages(for: [error])

        // Then
        let message = try #require(messages.first)
        #expect(messages.count == 1)
        #expect(message.contains("status=403"))
        #expect(message.contains("content_type=text/html"))
        #expect(message.contains("request=GET /wp-json/wc/v3/orders"))
        #expect(message.contains("excerpt=Just a moment... | Contact [email]"))
        #expect(!message.contains("private-name"))
    }

    @Test(arguments: [
        (#"{"code":"rest_forbidden","message":"Not allowed for admin@example.com"}"#, "excerpt=rest_forbidden | Not allowed for [email]"),
        (#"{"error":"unknown_token","message":"Unknown Token"}"#, "excerpt=unknown_token | Unknown Token"),
        (#"{"code":403,"message":"Blocked by firewall"}"#, "excerpt=Blocked by firewall")
    ])
    func test_logIfNeeded_when_response_has_error_message_then_logs_masked_message(response: String, expectedExcerpt: String) async {
        // When
        let messages = await loggedMessages(for: [.unacceptableStatusCode(statusCode: 403, response: Data(response.utf8))])

        // Then
        #expect(messages.count == 1)
        #expect(messages.first?.hasSuffix(expectedExcerpt) == true)
    }

    @Test func test_logIfNeeded_when_page_has_no_readable_text_then_logs_status_and_content_type() async throws {
        // Given
        let page = #"<html><head><script>location = "/captcha"</script></head><body></body></html>"#

        // When
        let messages = await loggedMessages(for: [.unacceptableStatusCode(statusCode: 403, response: Data(page.utf8))])

        // Then
        let message = try #require(messages.first)
        #expect(message.contains("status=403"))
        #expect(message.contains("content_type=text/html"))
        #expect(message.hasSuffix("excerpt="))
    }

    @Test func test_logIfNeeded_when_response_has_no_message_and_no_page_then_logs_nothing() async {
        // Given
        let responses = [#"{"billing":{"first_name":"private-name"}}"#, #"{"code":"rest_forbidden"}"#, ""]

        // When
        let messages = await loggedMessages(for: responses.map { .unacceptableStatusCode(statusCode: 403, response: Data($0.utf8)) })

        // Then
        #expect(messages.isEmpty)
    }
}

private extension FailedResponseLoggerTests {
    /// Messages are logged in order on a queue, so the message of the last page shows that all errors were handled.
    func loggedMessages(for errors: [NetworkError]) async -> [String] {
        let messages = Mutex<[String]>([])
        await withCheckedContinuation { continuation in
            let logger = FailedResponseLogger { message in
                if message.contains("last-page") {
                    continuation.resume()
                } else {
                    messages.withLock { $0.append(message) }
                }
            }
            let lastPage = NetworkError.notFound(response: Data("<p>last-page</p>".utf8))
            for error in errors + [lastPage] {
                logger.logIfNeeded(error: error, contentType: "text/html; charset=UTF-8", request: request)
            }
        }
        return messages.withLock { $0 }
    }
}
