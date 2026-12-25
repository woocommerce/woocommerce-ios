import XCTest
@testable import Yosemite
@testable import Networking

final class JetpackConnectionStoreTests: XCTestCase {

    private let siteURL = "http://test.com"

    /// Mock Dispatcher
    ///
    private var dispatcher: Dispatcher!

    /// Mock Network: Allows us to inject predefined responses!
    ///
    private var network: MockNetwork!

    override func setUp() {
        super.setUp()
        network = MockNetwork()
        dispatcher = Dispatcher()
    }

    func test_retrieveJetpackPluginDetails_returns_correct_plugin() throws {
        // Given
        let urlSuffix = "wp/v2/plugins/jetpack/jetpack"
        network.simulateResponse(requestUrlSuffix: urlSuffix, filename: "site-plugin-without-envelope")
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<SitePlugin, Error> = waitFor { promise in
            let action = JetpackConnectionAction.retrieveJetpackPluginDetails(siteID: 0) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let plugin = try XCTUnwrap(result.get())
        assertEqual(plugin.plugin, "jetpack/jetpack")
        assertEqual(plugin.status, .active)
        assertEqual(plugin.name, "Jetpack")
    }

    func test_retrieveJetpackPluginDetails_properly_relays_errors() {
        // Given
        let urlSuffix = "wp/v2/plugins/jetpack/jetpack"
        let error = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: urlSuffix, error: error)
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<SitePlugin, Error> = waitFor { promise in
            let action = JetpackConnectionAction.retrieveJetpackPluginDetails(siteID: 0) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? NetworkError, error)
    }

    func test_installJetpackPlugin_completes_successfully_when_the_installation_succeeds() throws {
        // Given
        let urlSuffix = "wp/v2/plugins"
        network.simulateResponse(requestUrlSuffix: urlSuffix, filename: "site-plugin-without-envelope")
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<Void, Error> = waitFor { promise in
            let action = JetpackConnectionAction.installJetpackPlugin(siteID: 0) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
    }

    func test_installJetpackPlugin_properly_relays_errors() {
        // Given
        let urlSuffix = "wp/v2/plugins"
        let error = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: urlSuffix, error: error)
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<Void, Error> = waitFor { promise in
            let action = JetpackConnectionAction.installJetpackPlugin(siteID: 0) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? NetworkError, error)
    }

    func test_activateJetpackPlugin_completes_successfully_when_the_activation_succeeds() throws {
        // Given
        let urlSuffix = "wp/v2/plugins/jetpack/jetpack"
        network.simulateResponse(requestUrlSuffix: urlSuffix, filename: "site-plugin-without-envelope")
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<Void, Error> = waitFor { promise in
            let action = JetpackConnectionAction.activateJetpackPlugin(siteID: 0) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
    }

    func test_activateJetpackPlugin_properly_relays_errors() {
        // Given
        let urlSuffix = "wp/v2/plugins/jetpack/jetpack"
        let error = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: urlSuffix, error: error)
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<Void, Error> = waitFor { promise in
            let action = JetpackConnectionAction.activateJetpackPlugin(siteID: 0) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? NetworkError, error)
    }

    @MainActor
    func test_fetchJetpackConnectionURL_returns_correct_url() async throws {
        // Given
        let urlSuffix = "/jetpack/v4/connection/url"
        network.simulateResponse(requestUrlSuffix: urlSuffix, filename: "jetpack-connection-url")
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<URL, Error> = try await waitForCompletion { completion in
            let action = JetpackConnectionAction.fetchJetpackConnectionURL(authenticatedWithWPCom: true,
                                                                            completion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let url = try XCTUnwrap(result.get())
        let expectedURL = "https://jetpack.wordpress.com/jetpack.authorize/1/?response_type=code&client_id=2099457"
        assertEqual(url.absoluteString, expectedURL)
    }

    @MainActor
    func test_fetchJetpackConnectionURL_properly_relays_errors() async throws {
        // Given
        let urlSuffix = "/jetpack/v4/connection/url"
        let error = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: urlSuffix, error: error)
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<URL, Error> = try await waitForCompletion { completion in
            let action = JetpackConnectionAction.fetchJetpackConnectionURL(authenticatedWithWPCom: false,
                                                                            completion: completion)
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? NetworkError, error)
    }

    @MainActor
    func test_fetchJetpackConnectionData_correctly_returns_parsed_user() async throws {
        // Given
        let urlSuffix = "/jetpack/v4/connection/data"
        network.simulateResponse(requestUrlSuffix: urlSuffix, filename: "jetpack-connected-user")
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<JetpackConnectionData, Error> = try await waitForCompletion { promise in
            let action = JetpackConnectionAction.fetchJetpackConnectionData(siteID: 0) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let user = try XCTUnwrap(result.get().currentUser)
        XCTAssertTrue(user.isConnected)
        XCTAssertNotNil(user.wpcomUser)
    }

    @MainActor
    func test_fetchJetpackConnectionData_properly_relays_errors() async throws {
        // Given
        let siteURL = "http://test.com"
        let urlSuffix = "/jetpack/v4/connection/data"
        let error = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: urlSuffix, error: error)
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<JetpackConnectionData, Error> = try await waitForCompletion { promise in
            let action = JetpackConnectionAction.fetchJetpackConnectionData(siteID: 0) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? NetworkError, error)
    }

    @MainActor
    func test_fetchJetpackConnectionStatus_correctly_returns_offline_mode() async throws {
        // Given
        let urlSuffix = "/jetpack/v4/connection"
        network.simulateResponse(requestUrlSuffix: urlSuffix, filename: "jetpack-connection-offline-mode")
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<JetpackConnectionStatus, Error> = try await waitForCompletion { promise in
            let action = JetpackConnectionAction.fetchJetpackConnectionStatus(siteID: 0) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let status = try XCTUnwrap(result.get())
        XCTAssertTrue(status.isInOfflineMode)
    }

    @MainActor
    func test_fetchJetpackConnectionStatus_properly_relays_errors() async throws {
        // Given
        let urlSuffix = "/jetpack/v4/connection"
        let error = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: urlSuffix, error: error)
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<JetpackConnectionStatus, Error> = try await waitForCompletion { promise in
            let action = JetpackConnectionAction.fetchJetpackConnectionStatus(siteID: 0) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? NetworkError, error)
    }

    @MainActor
    func test_loadWPComAccount_returns_parsed_account() async throws {
        // Given
        let store = JetpackConnectionStore(dispatcher: dispatcher)
        network.simulateResponse(requestUrlSuffix: "me", filename: "me")

        // When
        let result: Result<Account, Error> = try await waitForCompletion { promise in
            let setupAction = JetpackConnectionAction.loadWPComAccount(network: self.network) { account in
                promise(account)
            }
            store.onAction(setupAction)
        }

        // Then
        assertEqual("apiexamples", try result.get().username)
        assertEqual("example@example.blog", try result.get().email)
    }

    @MainActor
    func test_loadWPComAccount_returns_failure_upon_error() async throws {
        // Given
        let store = JetpackConnectionStore(dispatcher: dispatcher)
        network.simulateError(requestUrlSuffix: "me", error: NetworkError.notFound())

        // When
        let result: Result<Account, Error> = try await waitForCompletion { promise in
            let setupAction = JetpackConnectionAction.loadWPComAccount(network: self.network) { account in
                promise(account)
            }
            store.onAction(setupAction)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    @MainActor
    func test_registerSite_returns_correct_blogID() async throws {
        // Given
        let urlSuffix = "/jetpack/v4/connection/register"
        network.simulateResponse(requestUrlSuffix: urlSuffix, filename: "jetpack-connection-registration")
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<Int64, Error> = try await waitForCompletion { promise in
            let action = JetpackConnectionAction.registerSite { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let blogID = try XCTUnwrap(result.get())
        XCTAssertEqual(blogID, 1234567890)
    }

    @MainActor
    func test_registerSite_properly_relays_errors() async throws {
        // Given
        let urlSuffix = "/jetpack/v4/connection/register"
        let error = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: urlSuffix, error: error)
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<Int64, Error> = try await waitForCompletion { promise in
            let action = JetpackConnectionAction.registerSite { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? NetworkError, error)
    }

    @MainActor
    func test_provisionConnection_returns_correct_provision_response() async throws {
        // Given
        let urlSuffix = "/jetpack/v4/remote_provision"
        network.simulateResponse(requestUrlSuffix: urlSuffix, filename: "jetpack-connection-provision")
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<JetpackConnectionProvisionResponse, Error> = try await waitForCompletion { promise in
            let action = JetpackConnectionAction.provisionConnection { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let response = try XCTUnwrap(result.get())
        XCTAssertEqual(response.userId, 123456789)
        XCTAssertEqual(response.scope, "administrator")
        XCTAssertEqual(response.secret, "secret_token_12345")
    }

    @MainActor
    func test_provisionConnection_properly_relays_errors() async throws {
        // Given
        let urlSuffix = "/jetpack/v4/remote_provision"
        let error = NetworkError.unacceptableStatusCode(statusCode: 500)
        network.simulateError(requestUrlSuffix: urlSuffix, error: error)
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        let setupAction = JetpackConnectionAction.authenticate(siteURL: siteURL, network: network)
        store.onAction(setupAction)

        // When
        let result: Result<JetpackConnectionProvisionResponse, Error> = try await waitForCompletion { promise in
            let action = JetpackConnectionAction.provisionConnection { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? NetworkError, error)
    }

    @MainActor
    func test_finalizeJetpackConnection_returns_success_on_success() async throws {
        // Given
        let urlSuffix = "sites/134/jetpack-remote-connect-user"
        network.simulateResponse(requestUrlSuffix: urlSuffix, filename: "jetpack-connection-finalize-success")
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        // When
        let result: Result<Void, Error> = try await waitForCompletion { promise in
            let provisionResponse = JetpackConnectionProvisionResponse(userId: 123456789, scope: "administrator", secret: "secret_token_12345")
            let action = JetpackConnectionAction.finalizeConnection(siteID: 134,
                                                                    siteURL: "http://test.com",
                                                                    provisionResponse: provisionResponse,
                                                                    network: self.network) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
    }

    @MainActor
    func test_finalizeJetpackConnection_returns_error_on_failure() async throws {
        // Given
        let urlSuffix = "sites/134/jetpack-remote-connect-user"
        network.simulateResponse(requestUrlSuffix: urlSuffix, filename: "jetpack-connection-finalize-error")
        let store = JetpackConnectionStore(dispatcher: dispatcher)

        // When
        let result: Result<Void, Error> = try await waitForCompletion { promise in
            let provisionResponse = JetpackConnectionProvisionResponse(userId: 123456789, scope: "administrator", secret: "secret_token_12345")
            let action = JetpackConnectionAction.finalizeConnection(siteID: 134,
                                                                    siteURL: "http://test.com",
                                                                    provisionResponse: provisionResponse,
                                                                    network: self.network) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
        XCTAssertEqual(result.failure as? JetpackConnectionError, .alreadyConnected)
    }
}
