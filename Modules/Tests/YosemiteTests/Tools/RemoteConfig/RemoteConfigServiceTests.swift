import Foundation
import Testing
import Networking
@testable import Yosemite

@Suite(.timeLimit(.minutes(5)))
struct RemoteConfigServiceTests {
    private let remote = MockRemoteConfigRemote()
    private let userDefaults: UserDefaults

    init() throws {
        userDefaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    }

    // MARK: - Values

    @Test func test_defaults_when_encoded_and_decoded_then_round_trip_so_wire_names_stay_consistent() throws {
        // Given
        let defaults = RemoteConfigValues()

        // When
        let decoded = try JSONDecoder().decode(RemoteConfigValues.self, from: JSONEncoder().encode(defaults))

        // Then
        #expect(decoded == defaults)
    }

    @Test func test_values_when_nothing_fetched_or_saved_then_returns_defaults_so_reads_never_wait_for_network() {
        // When
        let sut = makeSUT()

        // Then
        #expect(sut.values == RemoteConfigValues())
        #expect(remote.invocations.isEmpty)
    }

    // MARK: - Merge

    @Test func test_merge_when_given_shared_test_response_then_accepts_only_values_that_fit_the_contract_type_rules() throws {
        // Given
        let fetched = try sharedTestResponseConfig()

        // When
        let merged = RemoteConfigService.merge(defaults: ContractValues(), fetched: fetched, overrides: nil)

        // Then
        var expected = ContractValues()
        expected.knownString = "11.0"
        expected.knownInt = 5
        expected.knownDouble = 1
        expected.knownBool = true
        expected.intGivenWholeFloat = 5
        #expect(merged == expected)
    }

    @Test func test_merge_when_one_value_has_the_wrong_type_then_other_keys_keep_their_fetched_values() {
        // Given
        let fetched = Data(#"{"known_string": "fetched", "known_int": "not an int"}"#.utf8)

        // When
        let merged = RemoteConfigService.merge(defaults: ContractValues(), fetched: fetched, overrides: nil)

        // Then
        #expect(merged.knownString == "fetched")
        #expect(merged.knownInt == ContractValues().knownInt)
    }

    @Test func test_merge_when_override_fetched_and_default_exist_then_override_beats_fetched_beats_default() {
        // Given
        let fetched = Data(#"{"known_string": "fetched", "known_int": 5}"#.utf8)
        let overrides = Data(#"{"known_string": "override"}"#.utf8)

        // When
        let merged = RemoteConfigService.merge(defaults: ContractValues(), fetched: fetched, overrides: overrides)

        // Then
        #expect(merged.knownString == "override")
        #expect(merged.knownInt == 5)
        #expect(merged.knownBool == ContractValues().knownBool)
    }

    @Test func test_merge_when_override_has_the_wrong_type_then_it_is_ignored_and_the_fetched_value_stays() {
        // Given
        let fetched = Data(#"{"known_int": 5}"#.utf8)
        let overrides = Data(#"{"known_int": "7"}"#.utf8)

        // When
        let merged = RemoteConfigService.merge(defaults: ContractValues(), fetched: fetched, overrides: overrides)

        // Then
        #expect(merged.knownInt == 5)
    }

    @Test func test_init_when_override_is_set_then_values_use_it_so_the_debug_panel_can_take_effect() {
        // When
        let sut = makeSUT(overrides: { Data(#"{"push_notifications_min_woo_version": "12.0"}"#.utf8) })

        // Then
        #expect(sut.values.pushNotificationsMinWooVersion == "12.0")
    }

    // MARK: - Refresh

    @Test func test_refresh_when_called_then_sends_identifier_and_marketing_version_so_the_server_picks_the_right_app() async {
        // Given
        let sut = makeSUT()

        // When
        await sut.refresh()

        // Then
        #expect(remote.invocations.map { $0.identifier } == [Constants.identifier])
        #expect(remote.invocations.map { $0.marketingVersion } == [Constants.marketingVersion])
    }

    @Test func test_refresh_when_fetch_succeeds_then_values_use_fetched_config_immediately() async {
        // Given
        let sut = makeSUT()
        remote.whenLoadingConfig(thenReturn: .success(Constants.fetchedConfig))

        // When
        let failure = await sut.refresh()

        // Then
        #expect(failure == nil)
        #expect(sut.values.pushNotificationsMinWooVersion == "11.0")
    }

    @Test func test_refresh_when_fetch_fails_then_keeps_last_values_so_a_bad_network_never_resets_config() async {
        // Given
        let sut = makeSUT()
        remote.whenLoadingConfig(thenReturn: .success(Constants.fetchedConfig))
        await sut.refresh()
        remote.whenLoadingConfig(thenReturn: .failure(NetworkError.unacceptableStatusCode(statusCode: 500)))

        // When
        await sut.refresh()

        // Then
        #expect(sut.values.pushNotificationsMinWooVersion == "11.0")
    }

    @Test func test_refresh_when_success_omits_a_key_then_that_key_goes_back_to_its_default_so_the_server_can_retract_values() async {
        // Given
        let sut = makeSUT()
        remote.whenLoadingConfig(thenReturn: .success(Constants.fetchedConfig))
        await sut.refresh()
        remote.whenLoadingConfig(thenReturn: .success(Data("{}".utf8)))

        // When
        await sut.refresh()

        // Then
        #expect(sut.values == RemoteConfigValues())
    }

    @Test func test_refresh_when_called_during_a_fetch_then_is_ignored_so_only_one_request_runs() async {
        // Given
        let sut = makeSUT()
        remote.whenLoadingConfig(thenReturn: .success(Constants.fetchedConfig))
        // The second trigger runs while the first fetch is still in flight.
        remote.onLoadConfig = { [remote] in
            guard remote.invocations.count == 1 else {
                return
            }
            await sut.refresh()
        }

        // When
        await sut.refresh()

        // Then
        #expect(remote.invocations.count == 1)
        #expect(sut.values.pushNotificationsMinWooVersion == "11.0")
    }

    @Test(arguments: [
        (Result<Data, Error>.failure(WordPressApiError.unknown(code: "unknown_identifier", message: "Unknown app identifier.")),
         RemoteConfigFetchFailure.unknownIdentifier),
        (.failure(WordPressApiError.unknown(code: "rest_no_route", message: "No route.")), .apiError(code: "rest_no_route")),
        (.failure(NetworkError.unacceptableStatusCode(statusCode: 500)), .httpStatus(500)),
        (.failure(NetworkError.notFound()), .httpStatus(404)),
        (.failure(RemoteConfigRemoteError.missingConfig), .decoding),
        (.failure(CocoaError(.propertyListReadCorrupt)), .decoding),
        (.success(Data("[1, 2]".utf8)), .decoding),
        (.failure(URLError(.notConnectedToInternet)), .other)
    ])
    func test_refresh_when_fetch_fails_then_returns_reason_so_failures_can_be_tracked(
        result: Result<Data, Error>,
        expectedFailure: RemoteConfigFetchFailure
    ) async {
        // Given
        let sut = makeSUT()
        remote.whenLoadingConfig(thenReturn: result)

        // When
        let failure = await sut.refresh()

        // Then
        #expect(failure == expectedFailure)
        #expect(sut.values == RemoteConfigValues())
    }

    // MARK: - Saved copy

    @Test func test_init_when_saved_copy_is_from_the_same_version_then_restores_it_so_launch_reads_last_fetched_values() async {
        // Given
        remote.whenLoadingConfig(thenReturn: .success(Constants.fetchedConfig))
        await makeSUT().refresh()

        // When
        let sut = makeSUT()

        // Then
        #expect(sut.values.pushNotificationsMinWooVersion == "11.0")
    }

    @Test func test_init_when_saved_copy_is_from_another_version_then_discards_it_so_values_never_leak_across_app_versions() async {
        // Given
        remote.whenLoadingConfig(thenReturn: .success(Constants.fetchedConfig))
        await makeSUT().refresh()

        // When
        let sut = makeSUT(marketingVersion: "99.9")

        // Then
        #expect(sut.values == RemoteConfigValues())
    }
}

private extension RemoteConfigServiceTests {
    enum Constants {
        static let identifier = "com.automattic.woocommerce"
        static let marketingVersion = "26.2"
        static let fetchedConfig = Data(#"{"push_notifications_min_woo_version": "11.0"}"#.utf8)
    }

    func makeSUT(marketingVersion: String = Constants.marketingVersion,
                 overrides: @escaping @Sendable () -> Data? = { nil }) -> RemoteConfigService {
        RemoteConfigService(remote: remote,
                            identifier: Constants.identifier,
                            marketingVersion: marketingVersion,
                            userDefaults: userDefaults,
                            overrides: overrides)
    }

    func sharedTestResponseConfig() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "remote-config-shared-test-response", withExtension: "json"))
        let envelope = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let config = try #require(envelope?["config"] as? [String: Any])
        return try JSONSerialization.data(withJSONObject: config)
    }
}

/// One key per row of the shared test response, typed as its name says.
private struct ContractValues: Codable, Equatable {
    var knownString = "default"
    var knownInt = -1
    var knownDouble = -1.0
    var knownBool = false
    var intGivenFraction = -1
    var stringGivenNumber = "default"
    var stringGivenBool = "default"
    var boolGivenString = false
    var boolGivenNumber = false
    var intGivenBool = -1
    var intGivenString = -1
    var intGivenWholeFloat = -1
    var intOutOfRange = -1
    var doubleGivenString = -1.0
    var nullValue = "default"
    var futureArray = "default"
    var futureObject = "default"

    enum CodingKeys: String, CodingKey {
        case knownString = "known_string"
        case knownInt = "known_int"
        case knownDouble = "known_double"
        case knownBool = "known_bool"
        case intGivenFraction = "int_given_fraction"
        case stringGivenNumber = "string_given_number"
        case stringGivenBool = "string_given_bool"
        case boolGivenString = "bool_given_string"
        case boolGivenNumber = "bool_given_number"
        case intGivenBool = "int_given_bool"
        case intGivenString = "int_given_string"
        case intGivenWholeFloat = "int_given_whole_float"
        case intOutOfRange = "int_out_of_range"
        case doubleGivenString = "double_given_string"
        case nullValue = "null_value"
        case futureArray = "future_array"
        case futureObject = "future_object"
    }
}
