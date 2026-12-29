import Network
import XCTest
import class Networking.UserAgent
import struct NetworkingCore.CookieNonceAuthenticationEndpoints
import enum NetworkingCore.CookieNonceAuthenticationResponseStage
@testable import WooCommerce

@MainActor
final class SiteCredentialLoginUseCaseTests: XCTestCase {

    func test_cancellation_when_login_page_passes_then_stops_before_credential_submission_without_terminal_callback() async {
        // Given
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: "https://test.com/wp-login.php", data: Data(loginForm().utf8))
        let useCase = SiteCredentialLoginUseCase(siteURL: "https://test.com", session: session, loginSession: loginSession)
        let pagePassed = expectation(description: "Login page validated")
        let terminal = expectation(description: "No completion after cancellation")
        terminal.isInverted = true
        useCase.setupHandlers(onLoginSuccess: { _ in terminal.fulfill() }, onLoginFailure: { _, _, _ in terminal.fulfill() })
        useCase.onStageSuccess = { [weak useCase] _ in
            useCase?.cancel()
            pagePassed.fulfill()
        }

        // When
        useCase.handleLogin(username: "merchant", password: "password")
        await fulfillment(of: [pagePassed], timeout: 1)
        await fulfillment(of: [terminal], timeout: 0.1)

        // Then
        XCTAssertEqual(session.requestCount, 1)
        XCTAssertEqual(loginSession.requestCount, 0)
    }

    func test_stage_progress_when_a_later_stage_fails_then_reports_only_validated_stages() async throws {
        for (index, stage) in credentialStages.enumerated() {
            // Given
            var passed = [CookieNonceAuthenticationResponseStage]()

            // When
            _ = try await responseFailure(at: stage, data: Data("unexpected page".utf8), onStageSuccess: { passed.append($0) })

            // Then
            XCTAssertEqual(passed, Array(credentialStages.prefix(index)))
        }
    }

    func test_handle_login_when_content_is_unexpected_then_reports_exact_stage_without_response_content() async throws {
        for stage in credentialStages {
            for data in [Data("<html>private-response-sentinel</html>".utf8), Data(), Data([0xff])] {
                // Given / When
                let error = try await responseFailure(at: stage, data: data)

                // Then
                guard case .unexpectedResponse(let failure) = error else {
                    XCTFail("Expected unexpected content at \(stage), got \(error)")
                    continue
                }
                XCTAssertEqual(failure.step, LoginUnexpectedResponseFailure(stage: stage).step)
                XCTAssertEqual(failure.statusCode, 200)
                XCTAssertEqual(failure.kind, .unexpectedContent)
                XCTAssertEqual(error.errorMessage, SiteCredentialLoginError.invalidLoginResponse.errorMessage)
                XCTAssertEqual(error.offersBrowserAlternative(at: stage), stage != .dashboard)
                XCTAssertFalse(String(describing: error).contains("private-response-sentinel"))
                XCTAssertFalse(String(describing: error.underlyingError.userInfo).contains("private-response-sentinel"))
                XCTAssertFalse(String(describing: (error as NSError).userInfo).contains("private-response-sentinel"))
            }
        }
    }

    func test_handle_login_when_response_has_private_content_then_carries_only_sanitized_diagnostics() async throws {
        for stage in credentialStages {
            // Given
            var logs = [String]()
            let html = """
            <html><head><title>Blocked</title><script>private-script</script></head>
            <body>qa@example.test 192.0.2.123 password=secret-marker token=private-token
            <input value="private-input"><div hidden>private-hidden</div></body></html>
            """

            // When
            let error = try await responseFailure(at: stage, data: Data(html.utf8), headers: ["Content-Type": "text/html; charset=UTF-8"],
                                                 logUnexpectedResponse: { logs.append($0) })

            // Then
            guard case .unexpectedResponse(let failure) = error else { return XCTFail("Expected unexpected response") }
            let methodAndPath: String = switch stage {
            case .preflight: "GET /wp-login.php"
            case .credentials: "POST /wp-login.php"
            case .dashboard: "GET /wp-admin"
            case .nonce: "GET /wp-admin/admin-ajax.php"
            }
            let expectedExcerpt = stage == .nonce ? nil : "Blocked | [email] [ip] password=[redacted] token=[redacted]"
            XCTAssertEqual(failure.diagnostics?.request, methodAndPath)
            XCTAssertEqual(failure.diagnostics?.contentType, "text/html")
            XCTAssertEqual(failure.diagnostics?.excerpt, expectedExcerpt)
            XCTAssertEqual(logs, ["[Site credential login: \(failure.step.rawValue)] Unexpected store response: kind=unexpected_content, status=200, " +
                                  "content_type=text/html, request=\(methodAndPath), excerpt=\(expectedExcerpt ?? "")"])
            XCTAssertEqual(error.errorCode, -1)
            XCTAssertFalse(String(reflecting: error).contains("Blocked"))
            XCTAssertFalse(String(describing: error.underlyingError.userInfo).contains("Blocked"))
        }
    }

    func test_handle_login_when_nonce_body_is_rejected_then_does_not_retain_nonce_text() async throws {
        // Given
        var logs = [String]()

        // When
        let error = try await responseFailure(at: .nonce, data: Data("private-nonce-value".utf8), logUnexpectedResponse: { logs.append($0) })

        // Then
        guard case .unexpectedResponse(let failure) = error else { return XCTFail("Expected unexpected response") }
        XCTAssertEqual(failure.statusCode, 200)
        XCTAssertEqual(failure.diagnostics?.request, "GET /wp-admin/admin-ajax.php")
        XCTAssertNil(failure.diagnostics?.excerpt)
        XCTAssertEqual(logs.count, 1)
        XCTAssertFalse(logs.joined().contains("private-nonce-value"))
    }

    func test_handle_login_when_nonce_follows_plugin_output_then_excerpt_omits_nonce() async throws {
        // Given
        var logs = [String]()
        let nonce = "ab12cd34ef"
        let body = """
        <br />
        <b>Warning</b>: Undefined variable $x in /wp-content/plugins/foo/foo.php on line 12<br />
        \(nonce)
        """

        // When
        let error = try await responseFailure(at: .nonce, data: Data(body.utf8),
                                             headers: ["Content-Type": "text/html; charset=UTF-8"],
                                             logUnexpectedResponse: { logs.append($0) })

        // Then
        guard case .unexpectedResponse(let failure) = error else { return XCTFail("Expected unexpected response") }
        XCTAssertEqual(failure.statusCode, 200)
        XCTAssertEqual(failure.diagnostics?.contentType, "text/html")
        XCTAssertEqual(failure.diagnostics?.request, "GET /wp-admin/admin-ajax.php")
        XCTAssertNil(failure.diagnostics?.excerpt)
        XCTAssertEqual(logs.count, 1)
        XCTAssertFalse(logs.joined().contains(nonce))
    }

    func test_handle_login_when_nonce_status_is_client_error_then_retains_and_logs_sanitized_excerpt() async throws {
        for (status, body, excerpt) in [(403, "Forbidden", "Forbidden"),
                                        (429, "Too Many Requests", "Too Many Requests"),
                                        (429, "Too Many Requests password=private-password", "Too Many Requests password=[redacted]")] {
            // Given
            var logs = [String]()

            // When
            let error = try await responseFailure(at: .nonce, data: Data(body.utf8), statusCode: status,
                                                 headers: ["Content-Type": "text/plain"], logUnexpectedResponse: { logs.append($0) })

            // Then
            guard case .unexpectedResponse(let failure) = error else { return XCTFail("Expected unexpected response") }
            XCTAssertEqual(failure.statusCode, status)
            XCTAssertEqual(failure.kind, .unacceptableStatusCode)
            XCTAssertEqual(failure.diagnostics?.excerpt, excerpt)
            XCTAssertEqual(logs.count, 1)
            XCTAssertTrue(logs.first?.contains("excerpt=\(excerpt)") == true)
            XCTAssertFalse(logs.joined().contains("private-password"))
        }
    }

    func test_handle_login_when_nonce_status_is_server_error_then_does_not_retain_body() async throws {
        for status in [500, 503] {
            for (body, contentType) in [("private-nonce-value", "text/plain"),
                                        ("<b>Warning</b><br />private-nonce-value", "text/html")] {
                // Given
                var logs = [String]()

                // When
                let error = try await responseFailure(at: .nonce, data: Data(body.utf8), statusCode: status,
                                                     headers: ["Content-Type": contentType], logUnexpectedResponse: { logs.append($0) })

                // Then
                guard case .unexpectedResponse(let failure) = error else { return XCTFail("Expected unexpected response") }
                XCTAssertEqual(failure.statusCode, status)
                XCTAssertEqual(failure.kind, .unacceptableStatusCode)
                XCTAssertNil(failure.diagnostics?.excerpt)
                XCTAssertEqual(logs.count, 1)
                XCTAssertFalse(logs.joined().contains("private-nonce-value"))
            }
        }
    }

    func test_handle_login_when_status_rejects_unexpected_content_then_reports_status_and_exact_stage() async throws {
        for stage in credentialStages {
            for code in [429, 500] {
                for data in [Data("<html>private-response-sentinel</html>".utf8), Data("Service unavailable".utf8), Data(), Data([0xff])] {
                    // Given
                    var logs = [String]()

                    // When
                    let error = try await responseFailure(at: stage, data: data, statusCode: code, logUnexpectedResponse: { logs.append($0) })

                    // Then
                    guard case .unexpectedResponse(let failure) = error else {
                        XCTFail("Expected unexpected status at \(stage), got \(error)")
                        continue
                    }
                    XCTAssertEqual(failure.step, LoginUnexpectedResponseFailure(stage: stage).step)
                    XCTAssertEqual(failure.statusCode, code)
                    XCTAssertEqual(failure.kind, .unacceptableStatusCode)
                    XCTAssertEqual(logs.count, 1)
                    XCTAssertTrue(logs.first?.contains("kind=unacceptable_status_code, status=\(code)") == true)
                    XCTAssertEqual(error.errorCode, code)
                    XCTAssertEqual(error.errorMessage, SiteCredentialLoginError.unacceptableStatusCode(code: code).errorMessage)
                    XCTAssertEqual(error.offersBrowserAlternative(at: stage), stage != .dashboard)
                }
            }
        }
    }

    func test_handle_login_when_status_rejects_recognized_content_then_preserves_plain_status_error() async throws {
        for stage in credentialStages where stage != .nonce {
            var documents = ["<div id=\"login_error\">Please solve the captcha</div>",
                             "document.querySelector('form').classList.add('shake')"]
            switch stage {
            case .preflight: documents.append(loginForm())
            case .dashboard: documents.append(authenticatedDashboard())
            case .credentials, .nonce: break
            }
            for document in documents {
                // Given
                var logs = [String]()

                // When
                let error = try await responseFailure(at: stage, data: Data(document.utf8), statusCode: 500, logUnexpectedResponse: { logs.append($0) })

                // Then
                guard case .unacceptableStatusCode(500) = error else {
                    XCTFail("Recognized content must retain the original status error, got \(error)")
                    continue
                }
                XCTAssertTrue(logs.isEmpty)
            }
        }
    }

    func test_handle_login_when_nonce_status_rejects_plain_text_or_login_html_then_reports_unexpected_status() async throws {
        // Given
        let bodies = ["Forbidden", "unavailable", "error", "validnonce",
                      "<div id=\"login_error\">Please solve the captcha</div>",
                      "document.querySelector('form').classList.add('shake')"]

        for code in [403, 429, 500, 503] {
            for body in bodies {
                // When
                let error = try await responseFailure(at: .nonce, data: Data(body.utf8), statusCode: code)

                // Then
                guard case .unexpectedResponse(let failure) = error else {
                    XCTFail("Expected unexpected status at nonce, got \(error)")
                    continue
                }
                XCTAssertEqual(failure.statusCode, code)
                XCTAssertEqual(failure.diagnostics?.request, "GET /wp-admin/admin-ajax.php")
                XCTAssertEqual(failure.kind, .unacceptableStatusCode)
                XCTAssertEqual(failure.step, .nonceRetrieval)
                XCTAssertTrue(error.offersBrowserAlternative(at: .nonce))
            }
        }
    }

    func test_handle_login_when_basic_authentication_is_required_then_does_not_classify_unexpected_content() async throws {
        for stage in credentialStages {
            // Given / When
            let error = try await responseFailure(at: stage, data: Data("Security page".utf8), statusCode: 401,
                                                 headers: ["WWW-Authenticate": "Basic realm=store"])

            // Then
            guard case .basicAuthenticationRequired = error else {
                XCTFail("Expected Basic authentication error, got \(error)")
                continue
            }
        }
    }

    func test_handle_login_when_local_endpoint_configuration_is_invalid_then_has_no_unexpected_response_context() async {
        // Given
        let session = MockURLSession()
        let useCase = SiteCredentialLoginUseCase(siteURL: "ftp://example.com", session: session)

        // When
        let result = await performLogin(using: useCase)

        // Then
        guard case .failure(.invalidLoginResponse) = result else {
            return XCTFail("Expected the original local configuration error")
        }
        XCTAssertEqual(session.requestCount, 0)
    }

    func test_cookieJar_is_cleared_upon_login() throws {
        // Given
        let cookieJar = MockCookieJar()
        cookieJar.setWordPressComCookie(username: "lalala")
        let useCase = SiteCredentialLoginUseCase(
            siteURL: "https://test.com",
            cookieJar: cookieJar,
            session: MockURLSession()
        )
        // confidence check
        let cookies = try XCTUnwrap(cookieJar.cookies)
        XCTAssertTrue(cookies.isNotEmpty)

        // When
        useCase.handleLogin(username: "test", password: "secret")

        // Then
        XCTAssertEqual(cookieJar.cookies?.isEmpty, true)
    }

    func test_sessionConfiguration_when_customURLProtocolIsPresent_then_removesProtocolClasses() {
        // Given
        let cookieJar = SiteCredentialLoginUseCase.makePrivateCookieJar()
        let baseConfiguration = URLSessionConfiguration.default
        baseConfiguration.protocolClasses = [SiteCredentialLoginTestURLProtocol.self]

        // When
        let configuration = SiteCredentialLoginUseCase.makeSessionConfiguration(
            cookieJar: cookieJar,
            baseConfiguration: baseConfiguration
        )

        // Then
        XCTAssertTrue(configuration.httpCookieStorage === cookieJar)
        XCTAssertEqual(configuration.httpShouldSetCookies, true)
        XCTAssertEqual(configuration.httpCookieAcceptPolicy, .always)
        XCTAssertEqual(configuration.protocolClasses?.isEmpty, true)
    }

    func test_make_private_cookie_jar_returns_non_shared_functional_cookie_storage() throws {
        // Given
        let cookieJar = SiteCredentialLoginUseCase.makePrivateCookieJar()
        let url = try XCTUnwrap(URL(string: "https://private-cookie-storage.test"))
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: url.host ?? "",
            .path: "/",
            .name: "private-cookie-storage-sentinel",
            .value: "present"
        ]))

        // When
        cookieJar.setCookie(cookie)

        // Then
        XCTAssertFalse(cookieJar === HTTPCookieStorage.shared)
        XCTAssertTrue(cookieJar.cookies(for: url)?.contains(cookie) == true)
        cookieJar.deleteCookie(cookie)
    }

    func test_handle_login_when_only_primary_session_is_injected_then_uses_it_for_the_entire_transaction() async throws {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let submissionURL = siteURL + "/credential-submit"
        let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm(action: submissionURL).utf8))
        session.simulateResponse(for: submissionURL, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: nonceURL, data: Data("validnonce".utf8))
        let useCase = SiteCredentialLoginUseCase(
            siteURL: siteURL,
            cookieJar: MockCookieJar(),
            session: session
        )

        // When
        let result = await performLogin(using: useCase)

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(session.receivedRequests.compactMap(\.httpMethod), ["GET", "POST", "GET"])
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL, submissionURL, nonceURL])
    }

    func test_handleLogin_when_loginRedirectLocation_is_absoluteSameOrigin_then_nonceRequestSucceeds() async {
        // Given
        let siteURL = "https://test.com"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath)
        loginSession.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            statusCode: 302,
            headerFields: ["Location": siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath]
        )
        session.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath,
            data: Data("validnonce".utf8)
        )

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(loginSession.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(session.requestCount, 2)
        XCTAssertEqual(
            session.receivedRequests.last?.url?.absoluteString,
            siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        )
    }

    func test_handleLogin_when_loginRedirectLocation_is_relative_then_resolves_and_sets_userAgent_headers() async throws {
        // Given
        let siteURL = "https://test.com"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath)
        loginSession.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            statusCode: 302,
            headerFields: ["Location": SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath]
        )
        session.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath,
            data: Data("validnonce".utf8)
        )

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(session.receivedRequests.first?.value(forHTTPHeaderField: "User-Agent"), UserAgent.defaultUserAgent)
        XCTAssertEqual(loginSession.lastRequest?.value(forHTTPHeaderField: "User-Agent"), UserAgent.defaultUserAgent)
        XCTAssertEqual(
            session.receivedRequests.last?.value(forHTTPHeaderField: "User-Agent"),
            UserAgent.defaultUserAgent
        )
        let defaultTimeoutInterval = URLRequest(url: try XCTUnwrap(URL(string: siteURL))).timeoutInterval
        XCTAssertEqual(session.receivedRequests.map(\.timeoutInterval), [defaultTimeoutInterval, defaultTimeoutInterval])
    }

    func test_handleLogin_when_loginRedirectLocation_is_subdirectoryRestNonce_then_nonceRequestSucceeds() async {
        // Given
        let siteURL = "https://test.com/blog"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        session.simulateResponse(for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath)
        loginSession.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            statusCode: 302,
            headerFields: ["Location": nonceURL]
        )
        session.simulateResponse(for: nonceURL, data: Data("validnonce".utf8))

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(session.receivedRequests.last?.url?.absoluteString, nonceURL)
    }

    func test_handleLogin_when_loginRedirectLocation_is_httpsUpgrade_then_nonceRequestSucceeds() async {
        // Given
        let siteURL = "http://test.com"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        let secureLoginURL = "https://test.com" + SiteCredentialLoginUseCase.Constants.loginPath
        let secureNonceURL = "https://test.com" + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        session.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            statusCode: 302,
            headerFields: ["Location": secureLoginURL]
        )
        session.simulateResponse(for: secureLoginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(
            for: secureLoginURL,
            statusCode: 302,
            headerFields: ["Location": secureNonceURL]
        )
        session.simulateResponse(for: secureNonceURL, data: Data("validnonce".utf8))

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(session.receivedRequests.last?.url?.absoluteString, secureNonceURL)
    }

    func test_handle_login_when_preflight_has_three_safe_redirects_then_nonce_request_succeeds() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let redirectURLs = (1...3).map { "\(siteURL)/login-step-\($0)" }
        let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": redirectURLs[0]])
        session.simulateResponse(for: redirectURLs[0], statusCode: 302, headerFields: ["Location": redirectURLs[1]])
        session.simulateResponse(for: redirectURLs[1], statusCode: 302, headerFields: ["Location": redirectURLs[2]])
        session.simulateResponse(for: redirectURLs[2], data: Data(loginForm().utf8))
        loginSession.simulateResponse(for: redirectURLs[2], statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: nonceURL, data: Data("validnonce".utf8))

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL] + redirectURLs + [nonceURL])
    }

    func test_handle_login_when_preflight_has_fourth_redirect_then_rejects_without_contacting_target() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let redirectURLs = (1...4).map { "\(siteURL)/login-step-\($0)" }
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": redirectURLs[0]])
        session.simulateResponse(for: redirectURLs[0], statusCode: 302, headerFields: ["Location": redirectURLs[1]])
        session.simulateResponse(for: redirectURLs[1], statusCode: 302, headerFields: ["Location": redirectURLs[2]])
        session.simulateResponse(for: redirectURLs[2], statusCode: 302, headerFields: ["Location": redirectURLs[3]])

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        assertFailure(result, matches: .invalidLoginResponse)
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL] + Array(redirectURLs.prefix(3)))
        XCTAssertFalse(session.receivedRequests.contains { $0.url?.absoluteString == redirectURLs[3] })
        XCTAssertEqual(loginSession.requestCount, 0)
    }

    func test_handle_login_when_form_action_is_same_site_then_posts_to_transaction_local_action() async throws {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let submissionURL = siteURL + "/custom-submit"
        let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm(action: "/custom-submit").utf8))
        loginSession.simulateResponse(for: submissionURL, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: nonceURL, data: Data("validnonce".utf8))

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(loginSession.lastRequest?.url?.absoluteString, submissionURL)
        let bodyData = try XCTUnwrap(loginSession.lastRequest?.httpBody)
        let body = try XCTUnwrap(String(data: bodyData, encoding: .utf8))
        XCTAssertTrue(body.contains("redirect_to=https://test.com/wp-admin/admin-ajax.php?action%3Drest-nonce"))
    }

    func test_handle_login_when_form_action_is_cross_origin_then_rejects_without_posting_credentials() async {
        // Given
        let siteURL = "https://test.com"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            data: Data(loginForm(action: "https://attacker.example/collect").utf8)
        )

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        assertFailure(result, matches: .invalidLoginResponse)
        XCTAssertEqual(loginSession.requestCount, 0)
    }

    func test_handle_login_when_preflight_fails_then_reports_login_entry_as_unverified() async {
        // Given
        let siteURL = "https://test.com"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            statusCode: 404
        )
        let useCase = SiteCredentialLoginUseCase(
            siteURL: siteURL,
            cookieJar: MockCookieJar(),
            session: session,
            loginSession: loginSession
        )
        let completion = expectation(description: "Login failure")
        var loginEntryVerified: Bool?
        var offersBrowserAlternative: Bool?
        useCase.setupHandlers(onLoginSuccess: { _ in
            XCTFail("Expected preflight failure")
            completion.fulfill()
        }, onLoginFailure: { _, verified, offersBrowser in
            loginEntryVerified = verified
            offersBrowserAlternative = offersBrowser
            completion.fulfill()
        })

        // When
        useCase.handleLogin(username: "test", password: "secret")
        await fulfillment(of: [completion], timeout: 1)

        // Then
        XCTAssertEqual(loginEntryVerified, false)
        XCTAssertEqual(offersBrowserAlternative, false)
        XCTAssertEqual(loginSession.requestCount, 0)
    }

    func test_handle_login_when_credentials_fail_after_preflight_then_reports_login_entry_as_verified() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        let invalidCredentialsHTML = loginForm() + "<script>document.querySelector('form').classList.add('shake')</script>"
        loginSession.simulateResponse(for: loginURL, data: Data(invalidCredentialsHTML.utf8))
        let useCase = SiteCredentialLoginUseCase(
            siteURL: siteURL,
            cookieJar: MockCookieJar(),
            session: session,
            loginSession: loginSession
        )
        let completion = expectation(description: "Login failure")
        var loginEntryVerified: Bool?
        var offersBrowserAlternative: Bool?
        useCase.setupHandlers(onLoginSuccess: { _ in
            XCTFail("Expected credential failure")
            completion.fulfill()
        }, onLoginFailure: { _, verified, offersBrowser in
            loginEntryVerified = verified
            offersBrowserAlternative = offersBrowser
            completion.fulfill()
        })

        // When
        useCase.handleLogin(username: "test", password: "secret")
        await fulfillment(of: [completion], timeout: 1)

        // Then
        XCTAssertEqual(loginEntryVerified, true)
        XCTAssertEqual(offersBrowserAlternative, true)
    }

    func test_handle_login_when_credentials_return_unauthorized_challenge_then_offers_browser_alternative() async {
        // Given
        let siteURL = "https://test.com"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        loginSession.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            data: Data("<html>Please solve this math problem to prove that you are not a bot.</html>".utf8),
            statusCode: 401
        )

        // When
        let outcome = await performLoginWithVerification(
            siteURL: siteURL,
            session: session,
            loginSession: loginSession
        )

        // Then
        guard case .failure(.unexpectedResponse(let failure)) = outcome.result else {
            return XCTFail("Expected unexpected credential response")
        }
        XCTAssertEqual(failure.statusCode, 401)
        XCTAssertEqual(failure.step, .credentialsSubmission)
        XCTAssertEqual(outcome.loginEntryVerified, true)
        XCTAssertEqual(outcome.offersBrowserAlternative, true)
    }

    func test_handle_login_when_login_page_response_is_unexpected_then_offers_browser_alternative() async {
        let responses: [(data: Data, statusCode: Int)] = [
            (Data("<html><body>Checking your browser</body></html>".utf8), 200),
            (Data("Forbidden".utf8), 403),
            (Data("Too many requests".utf8), 429),
            (Data("Service unavailable".utf8), 503)
        ]
        for response in responses {
            // Given
            let siteURL = "https://test.com"
            let session = MockURLSession()
            let loginSession = MockURLSession()
            session.simulateResponse(
                for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
                data: response.data,
                statusCode: response.statusCode
            )

            // When
            let outcome = await performLoginWithVerification(siteURL: siteURL, session: session, loginSession: loginSession)

            // Then
            guard case .failure(.unexpectedResponse(let failure)) = outcome.result else {
                XCTFail("Expected unexpected login page response, status \(response.statusCode)")
                continue
            }
            XCTAssertEqual(failure.step, .loginPage, "status \(response.statusCode)")
            XCTAssertEqual(outcome.loginEntryVerified, false, "status \(response.statusCode)")
            XCTAssertEqual(outcome.offersBrowserAlternative, true, "status \(response.statusCode)")
            XCTAssertEqual(loginSession.requestCount, 0, "status \(response.statusCode)")
        }
    }

    func test_handle_login_when_nonce_response_is_unexpected_then_offers_browser_alternative() async {
        let responses: [(data: Data, statusCode: Int)] = [
            (Data("<html><body>Checking your browser</body></html>".utf8), 200),
            (Data("Forbidden".utf8), 403),
            (Data("Too many requests".utf8), 429),
            (Data("Service unavailable".utf8), 503)
        ]
        for response in responses {
            // Given
            let siteURL = "https://test.com"
            let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
            let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
            let session = MockURLSession()
            let loginSession = MockURLSession()
            session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
            loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
            session.simulateResponse(for: nonceURL, data: response.data, statusCode: response.statusCode)

            // When
            let outcome = await performLoginWithVerification(siteURL: siteURL, session: session, loginSession: loginSession)

            // Then
            guard case .failure(.unexpectedResponse(let failure)) = outcome.result else {
                XCTFail("Expected unexpected nonce response, status \(response.statusCode)")
                continue
            }
            XCTAssertEqual(failure.step, .nonceRetrieval, "status \(response.statusCode)")
            XCTAssertEqual(outcome.loginEntryVerified, true, "status \(response.statusCode)")
            XCTAssertEqual(outcome.offersBrowserAlternative, true, "status \(response.statusCode)")
        }
    }

    func test_handle_login_when_dashboard_response_is_unexpected_then_does_not_offer_browser_alternative() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let adminURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + "/"
        let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: adminURL, data: Data("<html><body>Wrong address</body></html>".utf8))

        // When
        let outcome = await performLoginWithVerification(
            verifyAdminDashboard: true,
            siteURL: siteURL,
            session: session,
            loginSession: loginSession
        )

        // Then
        guard case .failure(.unexpectedResponse(let failure)) = outcome.result else {
            return XCTFail("Expected unexpected dashboard response")
        }
        XCTAssertEqual(failure.step, .dashboardVerification)
        XCTAssertEqual(outcome.offersBrowserAlternative, false)
    }

    func test_handle_login_when_credentials_return_two_factor_page_then_offers_browser_alternative() async {
        // Given
        let siteURL = "https://test.com"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        let twoFactorPage = "<form name=\"validate_2fa_form\" method=\"post\"><input name=\"authcode\" type=\"text\"></form>"
        loginSession.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            data: Data(twoFactorPage.utf8)
        )

        // When
        let outcome = await performLoginWithVerification(
            siteURL: siteURL,
            session: session,
            loginSession: loginSession
        )

        // Then
        guard case .failure(.unexpectedResponse(let failure)) = outcome.result else {
            return XCTFail("Expected unexpected credential response")
        }
        XCTAssertEqual(failure.statusCode, 200)
        XCTAssertEqual(failure.kind, .unexpectedContent)
        XCTAssertEqual(failure.step, .credentialsSubmission)
        XCTAssertEqual(outcome.loginEntryVerified, true)
        XCTAssertEqual(outcome.offersBrowserAlternative, true)
    }

    func test_handle_login_when_preflight_requires_basic_authentication_then_returns_basic_authentication_required() async {
        // Given
        let siteURL = "https://test.com"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            statusCode: 401,
            headerFields: ["WWW-Authenticate": "Basic realm=\"store\""]
        )

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        assertFailure(result, matches: .basicAuthenticationRequired)
        XCTAssertEqual(loginSession.requestCount, 0)
    }

    func test_handle_login_when_credentials_return_login_error_then_preserves_server_message() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        let invalidCredentialsHTML = "<div id=\"login_error\">Incorrect password</div>" + loginForm()
        loginSession.simulateResponse(for: loginURL, data: Data(invalidCredentialsHTML.utf8))

        // When
        let outcome = await performLoginWithVerification(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        assertFailure(outcome.result, matches: .loginFailed(message: "Incorrect password"))
        XCTAssertEqual(outcome.offersBrowserAlternative, true)
    }

    func test_handle_login_when_credentials_return_wordpress_shake_marker_then_returns_invalid_credentials() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        let invalidCredentialsHTML = "<div id=\"login_error\">Incorrect password</div>" + loginForm() +
            "<script>document.querySelector('form').classList.add('shake')</script>"
        loginSession.simulateResponse(for: loginURL, data: Data(invalidCredentialsHTML.utf8))

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        assertFailure(result, matches: .invalidCredentials)
    }

    func test_handle_login_when_injected_endpoints_match_site_then_uses_custom_entry_and_admin_paths() async throws {
        // Given
        let siteURL = "https://test.com/shop"
        let customLoginURL = try XCTUnwrap(URL(string: "https://test.com/private-login"))
        let customAdminURL = try XCTUnwrap(URL(string: "https://test.com/private-admin/"))
        let endpoints = try CookieNonceAuthenticationEndpoints(
            siteURL: XCTUnwrap(URL(string: siteURL)),
            loginEntryURL: customLoginURL,
            adminBaseURL: customAdminURL
        )
        let nonceURL = "https://test.com/private-admin/admin-ajax.php?action=rest-nonce"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: customLoginURL.absoluteString, data: Data(loginForm().utf8))
        loginSession.simulateResponse(for: customLoginURL.absoluteString, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: nonceURL, data: Data("validnonce".utf8))

        // When
        let result = await performLogin(siteURL: siteURL, endpoints: endpoints, session: session, loginSession: loginSession)

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(session.receivedRequests.first?.url, customLoginURL)
    }

    func test_handle_login_when_injected_endpoints_site_mismatches_initializer_then_rejects_without_request() async throws {
        // Given
        let siteURL = "https://test.com"
        let endpoints = try CookieNonceAuthenticationEndpoints(siteURL: XCTUnwrap(URL(string: "https://other.example")))
        let session = MockURLSession()
        let loginSession = MockURLSession()

        // When
        let result = await performLogin(siteURL: siteURL, endpoints: endpoints, session: session, loginSession: loginSession)

        // Then
        assertFailure(result, matches: .invalidLoginResponse)
        XCTAssertEqual(session.requestCount, 0)
        XCTAssertEqual(loginSession.requestCount, 0)
    }

    func test_handle_login_when_admin_verification_is_enabled_then_follows_safe_redirect_and_requires_dashboard() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let adminURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + "/"
        let dashboardURL = adminURL + "index.php"
        let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: adminURL, statusCode: 302, headerFields: ["Location": dashboardURL])
        let dashboard = "<body class=\"wp-admin index-php\"><div id=\"dashboard-widgets-wrap\"></div></body>"
        session.simulateResponse(for: dashboardURL, data: Data(dashboard.utf8))
        session.simulateResponse(for: nonceURL, data: Data("validnonce".utf8))

        // When
        let result = await performLogin(
            siteURL: siteURL,
            verifyAdminDashboard: true,
            session: session,
            loginSession: loginSession
        )

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(
            session.receivedRequests.compactMap(\.url?.absoluteString),
            [loginURL, adminURL, dashboardURL, nonceURL]
        )
    }

    func test_handle_login_when_admin_verification_returns_login_form_then_fails_before_nonce_request() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let adminURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + "/"
        let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
        let loginPage = loginForm() + "<script>document.querySelector('form').classList.add('shake')</script>"
        session.simulateResponse(for: adminURL, data: Data(loginPage.utf8))

        // When
        let outcome = await performLoginWithVerification(
            verifyAdminDashboard: true,
            siteURL: siteURL,
            session: session,
            loginSession: loginSession
        )

        // Then
        assertFailure(outcome.result, matches: .invalidCredentials)
        XCTAssertEqual(outcome.offersBrowserAlternative, false)
        XCTAssertFalse(session.receivedRequests.contains { $0.url?.absoluteString == nonceURL })
    }

    func test_handle_login_when_admin_verification_finds_dashboard_at_unexpected_path_then_rejects_it() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let adminURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + "/"
        let unexpectedDashboardURL = siteURL + "/other-admin/"
        let nonceURL = adminURL + "admin-ajax.php?action=rest-nonce"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: adminURL, statusCode: 302, headerFields: ["Location": unexpectedDashboardURL])
        let dashboard = "<body class=\"wp-admin index-php\"><div id=\"dashboard-widgets-wrap\"></div></body>"
        session.simulateResponse(for: unexpectedDashboardURL, data: Data(dashboard.utf8))

        // When
        let result = await performLogin(
            siteURL: siteURL,
            verifyAdminDashboard: true,
            session: session,
            loginSession: loginSession
        )

        // Then
        assertFailure(result, matches: .invalidLoginResponse)
        XCTAssertFalse(session.receivedRequests.contains { $0.url?.absoluteString == nonceURL })
    }

    func test_handle_login_when_endpoint_construction_fails_then_completes_asynchronously() async {
        // Given
        let session = MockURLSession()
        let loginSession = MockURLSession()
        let useCase = SiteCredentialLoginUseCase(
            siteURL: "not a valid absolute site URL",
            cookieJar: MockCookieJar(),
            session: session,
            loginSession: loginSession
        )
        let completion = expectation(description: "Login completion")
        var isLoading = true
        var receivedError: SiteCredentialLoginError?
        useCase.setupHandlers(onLoginSuccess: { _ in
            XCTFail("Expected endpoint validation to fail")
            completion.fulfill()
        }, onLoginFailure: { error, _, _ in
            receivedError = error
            isLoading = false
            completion.fulfill()
        })

        // When
        useCase.handleLogin(username: "username", password: "password")

        // Then
        XCTAssertTrue(isLoading)
        XCTAssertNil(receivedError)
        await fulfillment(of: [completion], timeout: 1)
        XCTAssertFalse(isLoading)
        assertError(receivedError, matches: .invalidLoginResponse)
        XCTAssertEqual(session.requestCount, 0)
        XCTAssertEqual(loginSession.requestCount, 0)
    }

    func test_handle_login_when_verified_credential_post_is_missing_then_returns_unacceptable_status_code() async {
        for statusCode in [404, 410] {
            // Given
            let siteURL = "https://test.com"
            let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
            let session = MockURLSession()
            let loginSession = MockURLSession()
            loginSession.simulateResponse(for: loginURL, statusCode: statusCode)

            // When
            let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

            // Then
            assertFailure(result, matches: .unacceptableStatusCode(code: statusCode))
        }
    }

    func test_handle_login_when_preflight_contains_malformed_or_decoy_markup_then_never_posts_credentials() async {
        for html in malformedLoginMarkup() {
            // Given
            let siteURL = "https://test.com"
            let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
            let session = MockURLSession()
            let loginSession = MockURLSession()
            session.simulateResponse(for: loginURL, data: Data(html.utf8))

            // When
            let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

            // Then
            assertFailure(result, matches: .invalidLoginResponse)
            XCTAssertEqual(loginSession.requestCount, 0, "Unexpected credential POST for markup: \(html)")
        }
    }

    func test_handle_login_when_admin_verification_has_three_safe_redirects_then_succeeds() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let adminURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + "/"
        let redirectURLs = [adminURL + "one", adminURL + "two", adminURL + "index.php"]
        let nonceURL = adminURL + "admin-ajax.php?action=rest-nonce"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: adminURL, statusCode: 302, headerFields: ["Location": redirectURLs[0]])
        session.simulateResponse(for: redirectURLs[0], statusCode: 302, headerFields: ["Location": redirectURLs[1]])
        session.simulateResponse(for: redirectURLs[1], statusCode: 302, headerFields: ["Location": redirectURLs[2]])
        session.simulateResponse(for: redirectURLs[2], data: Data(authenticatedDashboard().utf8))
        session.simulateResponse(for: nonceURL, data: Data("validnonce".utf8))

        // When
        let result = await performLogin(
            siteURL: siteURL,
            verifyAdminDashboard: true,
            session: session,
            loginSession: loginSession
        )

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL, adminURL] + redirectURLs + [nonceURL])
    }

    func test_handle_login_when_admin_verification_has_fourth_redirect_then_never_contacts_target() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let adminURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + "/"
        let redirectURLs = (1...4).map { adminURL + "step-\($0)" }
        let nonceURL = adminURL + "admin-ajax.php?action=rest-nonce"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: adminURL, statusCode: 302, headerFields: ["Location": redirectURLs[0]])
        session.simulateResponse(for: redirectURLs[0], statusCode: 302, headerFields: ["Location": redirectURLs[1]])
        session.simulateResponse(for: redirectURLs[1], statusCode: 302, headerFields: ["Location": redirectURLs[2]])
        session.simulateResponse(for: redirectURLs[2], statusCode: 302, headerFields: ["Location": redirectURLs[3]])

        // When
        let result = await performLogin(
            siteURL: siteURL,
            verifyAdminDashboard: true,
            session: session,
            loginSession: loginSession
        )

        // Then
        assertFailure(result, matches: .invalidLoginResponse)
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL, adminURL] + Array(redirectURLs.prefix(3)))
        XCTAssertFalse(session.receivedRequests.contains { $0.url?.absoluteString == redirectURLs[3] })
        XCTAssertFalse(session.receivedRequests.contains { $0.url?.absoluteString == nonceURL })
    }

    func test_handle_login_when_admin_verification_redirect_is_off_origin_then_never_contacts_destination() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let adminURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + "/"
        let nonceURL = adminURL + "admin-ajax.php?action=rest-nonce"
        let unsafeDestination = "https://attacker.example/wp-admin/"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: adminURL, statusCode: 302, headerFields: ["Location": unsafeDestination])

        // When
        let result = await performLogin(
            siteURL: siteURL,
            verifyAdminDashboard: true,
            session: session,
            loginSession: loginSession
        )

        // Then
        assertFailure(result, matches: .invalidLoginResponse)
        XCTAssertFalse(session.receivedRequests.contains { $0.url?.absoluteString == unsafeDestination })
        XCTAssertFalse(session.receivedRequests.contains { $0.url?.absoluteString == nonceURL })
    }

    func test_handle_login_when_retrieving_nonce_then_follow_up_is_bodyless_get() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: nonceURL, data: Data("validnonce".utf8))

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        XCTAssertNoThrow(try result.get())
        let nonceRequest = session.receivedRequests.last
        XCTAssertEqual(nonceRequest?.httpMethod, "GET")
        XCTAssertNil(nonceRequest?.httpBody)
        XCTAssertNil(nonceRequest?.httpBodyStream)
    }

    func test_handle_login_when_called_twice_then_each_attempt_starts_from_durable_entry() async throws {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + "/durable-entry"
        let redirectedLoginURL = siteURL + "/redirected-login"
        let submissionURL = siteURL + "/credential-submit"
        let endpoints = try CookieNonceAuthenticationEndpoints(
            siteURL: XCTUnwrap(URL(string: siteURL)),
            loginEntryURL: XCTUnwrap(URL(string: loginURL))
        )
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": redirectedLoginURL])
        session.simulateResponse(for: redirectedLoginURL, data: Data(loginForm(action: submissionURL).utf8))
        loginSession.simulateResponse(for: submissionURL, data: Data("<div id=\"login_error\">Try again</div>".utf8))
        let useCase = SiteCredentialLoginUseCase(
            siteURL: siteURL,
            endpoints: endpoints,
            cookieJar: MockCookieJar(),
            session: session,
            loginSession: loginSession
        )

        // When
        let firstResult = await performLogin(using: useCase)
        let secondResult = await performLogin(using: useCase)

        // Then
        assertFailure(firstResult, matches: .loginFailed(message: "Try again"))
        assertFailure(secondResult, matches: .loginFailed(message: "Try again"))
        XCTAssertEqual(
            session.receivedRequests.compactMap(\.url?.absoluteString),
            [loginURL, redirectedLoginURL, loginURL, redirectedLoginURL]
        )
        XCTAssertEqual(loginSession.receivedRequests.compactMap(\.url?.absoluteString), [submissionURL, submissionURL])
    }

    func test_handle_login_when_transport_fails_then_preserves_generic_failure() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let transportError = URLError(.notConnectedToInternet)
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateError(for: loginURL, error: transportError)

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        guard case .failure(.genericFailure(let underlyingError)) = result else {
            return XCTFail("Expected generic transport failure, received \(result)")
        }
        XCTAssertEqual((underlyingError as NSError).domain, NSURLErrorDomain)
        XCTAssertEqual((underlyingError as NSError).code, URLError.notConnectedToInternet.rawValue)
        XCTAssertEqual(loginSession.requestCount, 0)
    }

    func test_production_url_loading_keeps_cookies_private_and_carries_them_through_dashboard_and_nonce() async throws {
        // Given
        let server = try SiteCredentialLoginLoopbackServer(scenario: .successfulDashboardLogin)
        defer { server.stop() }
        let siteURL = try server.siteURL()
        let sentinel = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "shared-cookie-sentinel.invalid",
            .path: "/",
            .name: "site_credential_login_\(UUID().uuidString)",
            .value: "preserve"
        ]))
        HTTPCookieStorage.shared.setCookie(sentinel)
        defer { HTTPCookieStorage.shared.deleteCookie(sentinel) }
        let useCase = SiteCredentialLoginUseCase(siteURL: siteURL.absoluteString, verifyAdminDashboard: true)

        // When
        let result = await performLogin(using: useCase)

        // Then
        XCTAssertNoThrow(try result.get())
        let requests = server.receivedRequests
        let credentialRequest = try XCTUnwrap(requests.first { $0.method == "POST" })
        XCTAssertTrue(credentialRequest.headers["cookie"]?.contains("preflight_cookie=present") == true)
        let dashboardRequest = try XCTUnwrap(requests.first { $0.path == "/wp-admin/" })
        XCTAssertTrue(dashboardRequest.headers["cookie"]?.contains("login_cookie=present") == true)
        let nonceRequest = try XCTUnwrap(requests.first { $0.path == "/wp-admin/admin-ajax.php?action=rest-nonce" })
        XCTAssertEqual(nonceRequest.method, "GET")
        XCTAssertTrue(nonceRequest.body.isEmpty)
        XCTAssertTrue(nonceRequest.headers["cookie"]?.contains("login_cookie=present") == true)
        let sharedCookies = HTTPCookieStorage.shared.cookies ?? []
        XCTAssertTrue(sharedCookies.contains { $0.name == sentinel.name })
        XCTAssertFalse(sharedCookies.contains { cookie in
            cookie.domain == "127.0.0.1" && ["preflight_cookie", "login_cookie"].contains(cookie.name)
        })
    }

    func test_production_url_loading_when_preflight_requires_basic_authentication_then_returns_basic_authentication_required() async throws {
        // Given
        let server = try SiteCredentialLoginLoopbackServer(scenario: .basicAuthenticationRequired)
        defer { server.stop() }
        let useCase = SiteCredentialLoginUseCase(siteURL: try server.siteURL().absoluteString)

        // When
        let result = await performLogin(using: useCase)

        // Then
        assertFailure(result, matches: .basicAuthenticationRequired)
        let requests = server.receivedRequests
        XCTAssertFalse(requests.isEmpty)
        XCTAssertTrue(requests.allSatisfy { $0.method == "GET" })
        XCTAssertTrue(requests.allSatisfy { $0.path == "/wp-login.php" })
        XCTAssertTrue(requests.allSatisfy { $0.headers["authorization"] == nil })
        XCTAssertFalse(requests.contains { $0.method == "POST" })
    }

    func test_production_url_loading_blocks_body_preserving_non_exact_credential_redirect_target() async throws {
        // Given
        let server = try SiteCredentialLoginLoopbackServer(scenario: .bodyPreservingCredentialRedirect)
        defer { server.stop() }
        let siteURL = try server.siteURL()
        let useCase = SiteCredentialLoginUseCase(siteURL: siteURL.absoluteString)

        // When
        let result = await performLogin(using: useCase)

        // Then
        assertFailure(result, matches: .invalidLoginResponse)
        let credentialRequest = try XCTUnwrap(server.receivedRequests.first { $0.method == "POST" })
        XCTAssertFalse(credentialRequest.body.isEmpty)
        XCTAssertFalse(server.receivedRequests.contains { $0.path == "/body-preserving-target" })
    }

    func test_handle_login_when_credential_redirect_is_exact_admin_base_then_fetches_exact_nonce_without_requesting_redirect_target() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let adminURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + "/"
        let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL)
        loginSession.simulateResponse(
            for: loginURL,
            statusCode: 302,
            headerFields: ["Location": adminURL]
        )
        session.simulateResponse(for: nonceURL, data: Data("validnonce".utf8))

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        XCTAssertNoThrow(try result.get())
        XCTAssertEqual(loginSession.receivedRequests.compactMap(\.httpMethod), ["POST"])
        XCTAssertEqual(loginSession.receivedRequests.compactMap(\.url?.absoluteString), [loginURL])
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL, nonceURL])
        XCTAssertFalse(session.receivedRequests.contains { $0.url?.absoluteString == adminURL })
        XCTAssertEqual(session.receivedRequests.last?.httpMethod, "GET")
        XCTAssertNil(session.receivedRequests.last?.httpBody)
        XCTAssertNil(session.receivedRequests.last?.httpBodyStream)
    }

    func test_handle_login_when_credential_redirect_is_nonce_under_another_admin_then_returns_that_admin_without_configured_nonce() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let redirectedNonceURL = siteURL + "/hidden-admin/admin-ajax.php?action=rest-nonce"
        let configuredNonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath +
            SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(
            for: loginURL,
            statusCode: 302,
            headerFields: ["Location": redirectedNonceURL]
        )
        session.simulateResponse(for: redirectedNonceURL, data: Data("validnonce".utf8))
        session.simulateResponse(for: configuredNonceURL, data: Data("validnonce".utf8))

        // When
        let outcome = await performLoginWithVerification(
            siteURL: siteURL,
            session: session,
            loginSession: loginSession
        )

        // Then
        XCTAssertNoThrow(try outcome.result.get())
        XCTAssertEqual(outcome.provenEndpoints?.adminBaseURL.absoluteString, siteURL + "/hidden-admin/")
        XCTAssertEqual(loginSession.receivedRequests.compactMap(\.url?.absoluteString), [loginURL])
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL, redirectedNonceURL])
        XCTAssertEqual(session.receivedRequests.last?.httpMethod, "GET")
        XCTAssertNil(session.receivedRequests.last?.httpBody)
        XCTAssertNil(session.receivedRequests.last?.httpBodyStream)
    }

    func test_handle_login_when_redirected_admin_nonce_fails_then_falls_back_to_configured_admin() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let redirectedNonceURL = siteURL + "/hidden-admin/admin-ajax.php?action=rest-nonce"
        let configuredNonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath +
            SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(
            for: loginURL,
            statusCode: 302,
            headerFields: ["Location": redirectedNonceURL]
        )
        session.simulateResponse(for: redirectedNonceURL, statusCode: 302, headerFields: ["Location": configuredNonceURL])
        session.simulateResponse(for: configuredNonceURL, data: Data("validnonce".utf8))

        // When
        let outcome = await performLoginWithVerification(
            siteURL: siteURL,
            session: session,
            loginSession: loginSession
        )

        // Then
        XCTAssertNoThrow(try outcome.result.get())
        XCTAssertEqual(outcome.provenEndpoints?.adminBaseURL.absoluteString, siteURL + "/wp-admin/")
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL, redirectedNonceURL, configuredNonceURL])
    }

    func test_handle_login_when_redirected_admin_nonce_and_configured_nonce_are_missing_then_returns_admin_not_found() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let redirectedNonceURL = siteURL + "/hidden-admin/admin-ajax.php?action=rest-nonce"
        let configuredNonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath +
            SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(
            for: loginURL,
            statusCode: 302,
            headerFields: ["Location": redirectedNonceURL]
        )
        session.simulateResponse(for: redirectedNonceURL, statusCode: 404)
        session.simulateResponse(for: configuredNonceURL, statusCode: 404)

        // When
        let outcome = await performLoginWithVerification(
            siteURL: siteURL,
            session: session,
            loginSession: loginSession
        )

        // Then
        assertFailure(outcome.result, matches: .inaccessibleAdminPage)
        XCTAssertEqual(outcome.loginEntryVerified, true)
        XCTAssertEqual(loginSession.receivedRequests.compactMap(\.url?.absoluteString), [loginURL])
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL, redirectedNonceURL, configuredNonceURL])
        XCTAssertEqual(session.receivedRequests.last?.httpMethod, "GET")
        XCTAssertNil(session.receivedRequests.last?.httpBody)
        XCTAssertNil(session.receivedRequests.last?.httpBodyStream)
    }

    func test_handle_login_when_credential_redirect_is_unrelated_same_site_admin_then_rejects_without_requesting_target_or_nonce() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let unrelatedAdminURL = siteURL + "/other-admin/"
        let nonceURL = siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL)
        loginSession.simulateResponse(
            for: loginURL,
            statusCode: 302,
            headerFields: ["Location": unrelatedAdminURL]
        )

        // When
        let outcome = await performLoginWithVerification(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        assertFailure(outcome.result, matches: .invalidLoginResponse)
        XCTAssertEqual(outcome.offersBrowserAlternative, true)
        XCTAssertEqual(loginSession.receivedRequests.compactMap(\.httpMethod), ["POST"])
        XCTAssertEqual(loginSession.receivedRequests.compactMap(\.url?.absoluteString), [loginURL])
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL])
        XCTAssertFalse(session.receivedRequests.contains { $0.url?.absoluteString == unrelatedAdminURL })
        XCTAssertFalse(session.receivedRequests.contains { $0.url?.absoluteString == nonceURL })
    }

    func test_handleLogin_when_loginRedirectLocation_is_crossOriginRestNonce_then_returns_invalidLoginResponse() async {
        // Given
        let siteURL = "https://test.com"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let unsafeNonceURL = "https://example-attacker.test/wp-admin/admin-ajax.php?action=rest-nonce"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL)
        loginSession.simulateResponse(
            for: loginURL,
            statusCode: 302,
            headerFields: ["Location": unsafeNonceURL]
        )

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        assertFailure(result, matches: .invalidLoginResponse)
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL])
        XCTAssertEqual(loginSession.receivedRequests.compactMap(\.url?.absoluteString), [loginURL])
    }

    func test_browser_alternative_is_limited_to_credential_response_login_failures_and_unexpected_responses() {
        let credentialOnlyErrors: [SiteCredentialLoginError] = [
            .invalidCredentials,
            .invalidLoginResponse,
            .loginFailed(message: "Captcha required"),
            .unacceptableStatusCode(code: 401)
        ]
        for error in credentialOnlyErrors {
            XCTAssertTrue(error.offersBrowserAlternative(at: .credentials))
            XCTAssertFalse(error.offersBrowserAlternative(at: .preflight))
            XCTAssertFalse(error.offersBrowserAlternative(at: .dashboard))
            XCTAssertFalse(error.offersBrowserAlternative(at: .nonce))
        }

        for stage in [CookieNonceAuthenticationResponseStage.preflight, .credentials, .nonce] {
            for statusCode: Int? in [nil, 401, 429, 500] {
                let error = SiteCredentialLoginError.unexpectedResponse(.init(stage: stage, statusCode: statusCode))
                XCTAssertTrue(error.offersBrowserAlternative(at: stage), "\(stage), status \(String(describing: statusCode))")
            }
        }
        XCTAssertFalse(SiteCredentialLoginError.unexpectedResponse(.init(stage: .dashboard)).offersBrowserAlternative(at: .dashboard))

        let ineligibleErrors: [SiteCredentialLoginError] = [
            .basicAuthenticationRequired,
            .inaccessibleLoginPage,
            .inaccessibleAdminPage,
            .unacceptableStatusCode(code: 403),
            .unacceptableStatusCode(code: 500),
            .genericFailure(underlyingError: URLError(.notConnectedToInternet))
        ]
        for error in ineligibleErrors {
            XCTAssertFalse(error.offersBrowserAlternative(at: .credentials))
        }
    }

    func test_handleLogin_when_loginRedirectLocation_is_sameHostDifferentPortRestNonce_then_returns_invalidLoginResponse() async {
        // Given
        let siteURL = "https://test.com:8080"
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        let unsafeNonceURL = "https://test.com:9090/wp-admin/admin-ajax.php?action=rest-nonce"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL)
        loginSession.simulateResponse(
            for: loginURL,
            statusCode: 302,
            headerFields: ["Location": unsafeNonceURL]
        )

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        assertFailure(result, matches: .invalidLoginResponse)
        XCTAssertEqual(session.receivedRequests.compactMap(\.url?.absoluteString), [loginURL])
        XCTAssertEqual(loginSession.receivedRequests.compactMap(\.url?.absoluteString), [loginURL])
    }

    func test_handleLogin_when_manualNonceRequest_returns_notFound_then_returns_inaccessibleAdminPage() async {
        // Given
        let siteURL = "https://test.com"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath)
        loginSession.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            statusCode: 302,
            headerFields: ["Location": siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath]
        )
        session.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath,
            statusCode: 404
        )

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        assertFailure(result, matches: .inaccessibleAdminPage)
    }

    func test_handleLogin_when_manualNonceRequest_returns_rateLimited_then_returns_unacceptableStatusCode() async {
        // Given
        let siteURL = "https://test.com"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath)
        loginSession.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.loginPath,
            statusCode: 302,
            headerFields: ["Location": siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath]
        )
        session.simulateResponse(
            for: siteURL + SiteCredentialLoginUseCase.Constants.adminPath + SiteCredentialLoginUseCase.Constants.wporgNoncePath,
            statusCode: 429
        )

        // When
        let result = await performLogin(siteURL: siteURL, session: session, loginSession: loginSession)

        // Then
        assertFailure(result, matches: .unacceptableStatusCode(code: 429))
    }
}

private final class SiteCredentialLoginTestURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        false
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {}

    override func stopLoading() {}
}

private final class SiteCredentialLoginLoopbackServer: @unchecked Sendable {
    enum Scenario: Equatable {
        case successfulDashboardLogin
        case bodyPreservingCredentialRedirect
        case basicAuthenticationRequired
    }

    struct Request: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
    }

    private struct Response {
        let status: String
        let headers: [String: String]
        let body: Data
    }

    enum ServerError: Error {
        case failedToStart
        case missingPort
    }

    private let scenario: Scenario
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.woocommerce.site-credential-login-test-server")
    private let readiness = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var didResolveReadiness = false
    private var startupError: NWError?
    private var requests = [Request]()

    init(scenario: Scenario) throws {
        self.scenario = scenario
        self.listener = try NWListener(using: .tcp, on: .any)
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.resolveReadiness()
            case .failed(let error):
                self?.resolveReadiness(error: error)
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)

        guard readiness.wait(timeout: .now() + 5) == .success else {
            listener.cancel()
            throw ServerError.failedToStart
        }
        if startupError != nil {
            listener.cancel()
            throw ServerError.failedToStart
        }
    }

    var receivedRequests: [Request] {
        lock.withLock { requests }
    }

    func siteURL() throws -> URL {
        guard let port = listener.port?.rawValue,
              let url = URL(string: "http://127.0.0.1:\(port)") else {
            throw ServerError.missingPort
        }
        return url
    }

    func stop() {
        listener.stateUpdateHandler = nil
        listener.newConnectionHandler = nil
        listener.cancel()
        queue.sync {}
    }
}

private extension SiteCredentialLoginLoopbackServer {
    func resolveReadiness(error: NWError? = nil) {
        let shouldSignal = lock.withLock { () -> Bool in
            guard didResolveReadiness == false else {
                return false
            }
            didResolveReadiness = true
            startupError = error
            return true
        }
        if shouldSignal {
            readiness.signal()
        }
    }

    func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, accumulatedData: Data())
    }

    func receive(on connection: NWConnection, accumulatedData: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1_024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var accumulatedData = accumulatedData
            if let data {
                accumulatedData.append(data)
            }
            if let requestLength = Self.requestLength(in: accumulatedData), accumulatedData.count >= requestLength {
                guard let request = Self.parseRequest(from: accumulatedData, length: requestLength) else {
                    connection.cancel()
                    return
                }
                lock.withLock {
                    self.requests.append(request)
                }
                send(response(for: request), on: connection)
            } else if error != nil || isComplete {
                connection.cancel()
            } else {
                receive(on: connection, accumulatedData: accumulatedData)
            }
        }
    }

    private func response(for request: Request) -> Response {
        switch (request.method, request.path) {
        case ("GET", "/wp-login.php") where scenario == .basicAuthenticationRequired:
            return Response(
                status: "401 Unauthorized",
                headers: ["WWW-Authenticate": "Basic realm=\"site-credential-login-sentinel\""],
                body: Data()
            )
        case ("GET", "/wp-login.php"):
            return Response(
                status: "200 OK",
                headers: ["Content-Type": "text/html", "Set-Cookie": "preflight_cookie=present; Path=/"],
                body: Data(Self.loginForm.utf8)
            )
        case ("POST", "/credential-submit") where scenario == .successfulDashboardLogin:
            return Response(
                status: "302 Found",
                headers: [
                    "Location": "/wp-admin/admin-ajax.php?action=rest-nonce",
                    "Set-Cookie": "login_cookie=present; Path=/"
                ],
                body: Data()
            )
        case ("POST", "/credential-submit"):
            return Response(
                status: "307 Temporary Redirect",
                headers: ["Location": "/body-preserving-target"],
                body: Data()
            )
        case ("GET", "/wp-admin/"):
            return Response(status: "200 OK", headers: ["Content-Type": "text/html"], body: Data(Self.dashboard.utf8))
        case ("GET", "/wp-admin/admin-ajax.php?action=rest-nonce"):
            return Response(status: "200 OK", headers: [:], body: Data("validnonce".utf8))
        default:
            return Response(status: "404 Not Found", headers: [:], body: Data())
        }
    }

    private func send(_ response: Response, on connection: NWConnection) {
        var headers = response.headers
        headers["Content-Length"] = String(response.body.count)
        headers["Connection"] = "close"
        let headerLines = headers.map { "\($0.key): \($0.value)" }.joined(separator: "\r\n")
        var data = Data("HTTP/1.1 \(response.status)\r\n\(headerLines)\r\n\r\n".utf8)
        data.append(response.body)
        connection.send(content: data, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    static func requestLength(in data: Data) -> Int? {
        let separator = Data("\r\n\r\n".utf8)
        guard let separatorRange = data.range(of: separator),
              let headers = String(data: data[..<separatorRange.lowerBound], encoding: .utf8) else {
            return nil
        }
        let contentLength = headers.components(separatedBy: "\r\n")
            .first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
        return separatorRange.upperBound + contentLength
    }

    static func parseRequest(from data: Data, length: Int) -> Request? {
        let separator = Data("\r\n\r\n".utf8)
        guard let separatorRange = data.range(of: separator),
              let headerText = String(data: data[..<separatorRange.lowerBound], encoding: .utf8) else {
            return nil
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return nil
        }
        let requestParts = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard requestParts.count >= 2 else {
            return nil
        }
        let headers = lines.dropFirst().reduce(into: [String: String]()) { result, line in
            guard let separatorIndex = line.firstIndex(of: ":") else {
                return
            }
            let name = line[..<separatorIndex].lowercased()
            let value = line[line.index(after: separatorIndex)...].trimmingCharacters(in: .whitespaces)
            result[name] = value
        }
        let body = data.subdata(in: separatorRange.upperBound..<length)
        return Request(method: requestParts[0], path: requestParts[1], headers: headers, body: body)
    }

    static let loginForm = """
        <form id="loginform" name="loginform" method="post" action="/credential-submit">
        <input name="log" id="user_login" type="text">
        <input name="pwd" id="user_pass" type="password">
        </form>
        """

    static let dashboard = "<body class=\"wp-admin index-php\"><div id=\"dashboard-widgets-wrap\"></div></body>"
}

// MARK: - Helpers
private extension SiteCredentialLoginUseCaseTests {
    var credentialStages: [CookieNonceAuthenticationResponseStage] { [.preflight, .credentials, .dashboard, .nonce] }

    func responseFailure(at stage: CookieNonceAuthenticationResponseStage, data: Data,
                         statusCode: Int = 200, headers: [String: String]? = nil,
                         logUnexpectedResponse: @escaping (String) -> Void = { _ in },
                         onStageSuccess: ((CookieNonceAuthenticationResponseStage) -> Void)? = nil) async throws -> SiteCredentialLoginError {
        let siteURL = "https://test.com"
        let loginURL = siteURL + "/wp-login.php"
        let adminURL = siteURL + "/wp-admin/"
        let nonceURL = siteURL + "/wp-admin/admin-ajax.php?action=rest-nonce"
        let session = MockURLSession()
        let loginSession = MockURLSession()
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
        loginSession.simulateResponse(for: loginURL, statusCode: 302, headerFields: ["Location": nonceURL])
        session.simulateResponse(for: adminURL, data: Data(authenticatedDashboard().utf8))
        session.simulateResponse(for: nonceURL, data: Data("validnonce".utf8))
        let responseURL: String = switch stage {
        case .preflight, .credentials: loginURL
        case .dashboard: adminURL
        case .nonce: nonceURL
        }
        let targetSession = stage == .credentials ? loginSession : session
        targetSession.simulateResponse(for: responseURL, data: data, statusCode: statusCode, headerFields: headers)
        let useCase = SiteCredentialLoginUseCase(siteURL: siteURL, verifyAdminDashboard: true,
                                                session: session, loginSession: loginSession, logUnexpectedResponse: logUnexpectedResponse)
        useCase.onStageSuccess = onStageSuccess
        let result = await performLogin(using: useCase)
        guard case .failure(let error) = result else {
            XCTFail("Expected failure at \(stage)")
            throw NSError(domain: "ExpectedFailure", code: 1)
        }
        return error
    }

    func performLogin(siteURL: String,
                      endpoints: CookieNonceAuthenticationEndpoints? = nil,
                      verifyAdminDashboard: Bool = false,
                      session: MockURLSession,
                      loginSession: MockURLSession) async -> Result<Void, SiteCredentialLoginError> {
        if endpoints == nil {
            configureDefaultLoginForm(siteURL: siteURL, session: session)
        }
        let useCase = SiteCredentialLoginUseCase(
            siteURL: siteURL,
            endpoints: endpoints,
            verifyAdminDashboard: verifyAdminDashboard,
            cookieJar: MockCookieJar(),
            session: session,
            loginSession: loginSession
        )

        return await performLogin(using: useCase)
    }

    /// The login result plus, on failure, whether the configured login entry had already been verified.
    struct LoginOutcome {
        let result: Result<Void, SiteCredentialLoginError>
        let loginEntryVerified: Bool?
        let offersBrowserAlternative: Bool?
        var provenEndpoints: CookieNonceAuthenticationEndpoints?
    }

    func performLoginWithVerification(endpoints: CookieNonceAuthenticationEndpoints? = nil,
                                      verifyAdminDashboard: Bool = false,
                                      siteURL: String,
                                      session: MockURLSession,
                                      loginSession: MockURLSession) async -> LoginOutcome {
        if endpoints == nil {
            configureDefaultLoginForm(siteURL: siteURL, session: session)
        }
        let useCase = SiteCredentialLoginUseCase(
            siteURL: siteURL,
            endpoints: endpoints,
            verifyAdminDashboard: verifyAdminDashboard,
            cookieJar: MockCookieJar(),
            session: session,
            loginSession: loginSession
        )

        return await performLoginWithVerification(using: useCase)
    }

    func performLogin(using useCase: SiteCredentialLoginUseCase) async -> Result<Void, SiteCredentialLoginError> {
        await performLoginWithVerification(using: useCase).result
    }

    func performLoginWithVerification(using useCase: SiteCredentialLoginUseCase) async -> LoginOutcome {
        return await withCheckedContinuation { continuation in
            useCase.setupHandlers(onLoginSuccess: { provenEndpoints in
                continuation.resume(returning: LoginOutcome(
                    result: .success(()),
                    loginEntryVerified: nil,
                    offersBrowserAlternative: nil,
                    provenEndpoints: provenEndpoints
                ))
            }, onLoginFailure: { error, loginEntryVerified, offersBrowserAlternative in
                continuation.resume(
                    returning: LoginOutcome(
                        result: .failure(error),
                        loginEntryVerified: loginEntryVerified,
                        offersBrowserAlternative: offersBrowserAlternative
                    )
                )
            })

            useCase.handleLogin(username: "test", password: "secret")
        }
    }

    func configureDefaultLoginForm(siteURL: String, session: MockURLSession) {
        let loginURL = siteURL + SiteCredentialLoginUseCase.Constants.loginPath
        if let configured = session.responses[loginURL],
           let response = configured.1 as? HTTPURLResponse,
           response.statusCode != 200 || configured.0.isEmpty == false {
            return
        }
        session.simulateResponse(for: loginURL, data: Data(loginForm().utf8))
    }

    func loginForm(action: String? = nil) -> String {
        let action = action.map { " action=\"\($0)\"" } ?? ""
        return "<form id=\"loginform\" name=\"loginform\" method=\"post\"\(action)>" +
            "<input name=\"log\" id=\"user_login\" type=\"text\">" +
            "<input name=\"pwd\" id=\"user_pass\" type=\"password\"></form>"
    }

    func malformedLoginMarkup() -> [String] {
        let form = loginForm()
        return [
            form.replacingOccurrences(of: " name=\"loginform\"", with: ""),
            form.replacingOccurrences(of: "method=\"post\"", with: "method=\"get\""),
            form.replacingOccurrences(of: "type=\"password\"", with: "type=\"hidden\""),
            form + form,
            "<script>\(form)</script>"
        ]
    }

    func authenticatedDashboard() -> String {
        "<body class=\"wp-admin index-php\"><div id=\"dashboard-widgets-wrap\"></div></body>"
    }

    func assertError(_ actualError: SiteCredentialLoginError?,
                     matches expectedError: SiteCredentialLoginError,
                     file: StaticString = #filePath,
                     line: UInt = #line) {
        guard let actualError else {
            return XCTFail("Expected an error", file: file, line: line)
        }
        assertFailure(.failure(actualError), matches: expectedError, file: file, line: line)
    }

    func assertFailure(_ result: Result<Void, SiteCredentialLoginError>,
                       matches expectedError: SiteCredentialLoginError,
                       file: StaticString = #filePath,
                       line: UInt = #line) {
        guard case .failure(let actualError) = result else {
            XCTFail("Expected failure result", file: file, line: line)
            return
        }

        switch (actualError.presentationError, expectedError) {
        case (.invalidLoginResponse, .invalidLoginResponse),
             (.inaccessibleAdminPage, .inaccessibleAdminPage),
             (.inaccessibleLoginPage, .inaccessibleLoginPage),
             (.basicAuthenticationRequired, .basicAuthenticationRequired),
             (.invalidCredentials, .invalidCredentials):
            break
        case let (.unacceptableStatusCode(actualCode), .unacceptableStatusCode(expectedCode)):
            XCTAssertEqual(actualCode, expectedCode, file: file, line: line)
        case let (.loginFailed(actualMessage), .loginFailed(expectedMessage)):
            XCTAssertEqual(actualMessage, expectedMessage, file: file, line: line)
        default:
            XCTFail("Unexpected error: \(actualError)", file: file, line: line)
        }
    }
}
