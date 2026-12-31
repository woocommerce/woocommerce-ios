import Foundation
import Synchronization
import Testing
@testable import Networking
@testable import Yosemite

@Suite(.timeLimit(.minutes(5)))
struct RemoteConfigServiceTests {
    private let remote = MockMobileConfigRemote()
    private let clock = TestClock()
    private let userDefaults: UserDefaults
    private let overrideStore: RemoteConfigOverrideStore

    init() throws {
        userDefaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        overrideStore = RemoteConfigOverrideStore(userDefaults: userDefaults)
    }

    // MARK: - Values

    @Test func test_value_when_nothing_fetched_or_saved_then_returns_the_default_so_reads_never_wait_for_network() {
        // When
        let sut = makeSUT()

        // Then
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "10.9.2")
        #expect(remote.invocations.isEmpty)
    }

    @Test func test_all_when_listing_keys_then_wire_names_are_unique_so_no_key_hides_another() {
        // When
        let wireNames = AnyRemoteConfigKey.all.map(\.wireName)

        // Then
        #expect(Set(wireNames).count == wireNames.count)
    }

    @Test func test_value_when_given_the_shared_test_response_then_uses_only_values_that_fit_the_contract_type_rules() async {
        // Given
        let network = MockNetwork()
        network.simulateResponse(requestUrlSuffix: "mobile/config", filename: "remote-config-shared-test-response")
        let sut = makeSUT(remote: MobileConfigRemote(network: network))

        // When
        let failure = await sut.refresh()

        // Then
        #expect(failure == nil)
        let expected: [(AnyRemoteConfigKey, RemoteConfigValue)] = [
            (ContractKeys.knownString, .string("11.0")),
            (ContractKeys.knownInt, .int(5)),
            (ContractKeys.knownDouble, .double(1)),
            (ContractKeys.knownBool, .bool(true)),
            (ContractKeys.intGivenFraction, .int(-1)),
            (ContractKeys.stringGivenNumber, .string("default")),
            (ContractKeys.stringGivenBool, .string("default")),
            (ContractKeys.boolGivenString, .bool(false)),
            (ContractKeys.boolGivenNumber, .bool(false)),
            (ContractKeys.intGivenBool, .int(-1)),
            (ContractKeys.intGivenString, .int(-1)),
            (ContractKeys.intGivenWholeFloat, .int(5)),
            (ContractKeys.intOutOfRange, .int(-1)),
            (ContractKeys.doubleGivenString, .double(-1)),
            (ContractKeys.nullValue, .string("default")),
            (ContractKeys.futureArray, .string("default")),
            (ContractKeys.futureObject, .string("default"))
        ]
        for (key, value) in expected {
            #expect(sut.value(for: key) == value, "\(key.wireName)")
        }
    }

    @Test func test_value_when_override_fetched_and_default_exist_then_override_beats_fetched_beats_default() async {
        // Given
        remote.whenLoadingConfig(thenReturn: .success(["known_string": .string("fetched"), "known_int": .int(5)]))
        let sut = makeSUT()
        sut.setOverride(.string("override"), forKey: "known_string")

        // When
        await sut.refresh()

        // Then
        #expect(sut.value(for: ContractKeys.knownString) == .string("override"))
        #expect(sut.value(for: ContractKeys.knownInt) == .int(5))
        #expect(sut.value(for: ContractKeys.knownBool) == .bool(false))
    }

    @Test func test_value_when_override_has_the_wrong_type_then_it_is_ignored_and_the_fetched_value_stays() async {
        // Given
        remote.whenLoadingConfig(thenReturn: .success(["known_int": .int(5)]))
        let sut = makeSUT()
        sut.setOverride(.string("7"), forKey: "known_int")

        // When
        await sut.refresh()

        // Then
        #expect(sut.value(for: ContractKeys.knownInt) == .int(5))
        #expect(sut.overrides == ["known_int": .string("7")])
    }

    @Test func test_init_when_override_is_set_then_value_uses_it_so_the_debug_panel_can_take_effect() {
        // Given
        overrideStore.setOverride(.string("12.0"), forKey: "push_notifications_min_woo_version")

        // When
        let sut = makeSUT()

        // Then
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "12.0")
    }

    @Test func test_setOverride_when_called_then_value_uses_it_without_a_fetch_and_it_survives_a_relaunch() {
        // Given
        let sut = makeSUT()

        // When
        sut.setOverride(.string("12.0"), forKey: "push_notifications_min_woo_version")

        // Then
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "12.0")
        #expect(makeSUT().value(for: .pushNotificationsMinWooVersion) == "12.0")
        #expect(remote.invocations.isEmpty)
    }

    @Test func test_removeAllOverrides_when_overrides_are_set_then_values_go_back_to_their_defaults_after_a_relaunch_too() {
        // Given
        let sut = makeSUT()
        sut.setOverride(.string("12.0"), forKey: "push_notifications_min_woo_version")

        // When
        sut.removeAllOverrides()

        // Then
        #expect(sut.overrides.isEmpty)
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "10.9.2")
        #expect(makeSUT().overrides.isEmpty)
    }

    @Test func test_setOverride_when_there_is_no_override_store_then_does_nothing_so_App_Store_builds_ignore_overrides() {
        // Given
        let sut = makeSUT(hasOverrideStore: false)

        // When
        sut.setOverride(.string("12.0"), forKey: "push_notifications_min_woo_version")

        // Then
        #expect(sut.overrides.isEmpty)
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "10.9.2")
        #expect(overrideStore.overrides.isEmpty)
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
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "11.0")
    }

    @Test func test_refresh_when_fetch_fails_then_keeps_last_values_so_a_bad_network_never_resets_config() async {
        // Given
        let sut = makeSUT()
        remote.whenLoadingConfig(thenReturn: .success(Constants.fetchedConfig))
        await sut.refresh()
        remote.whenLoadingConfig(thenReturn: .failure(NetworkError.unacceptableStatusCode(statusCode: 500)))

        // When
        await sut.refresh(force: true)

        // Then
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "11.0")
        #expect(sut.fetchedConfig == Constants.fetchedConfig)
    }

    @Test func test_refresh_when_success_omits_a_key_then_that_key_goes_back_to_its_default_so_the_server_can_retract_values() async {
        // Given
        let sut = makeSUT()
        remote.whenLoadingConfig(thenReturn: .success(Constants.fetchedConfig))
        await sut.refresh()
        remote.whenLoadingConfig(thenReturn: .success([:]))

        // When
        await sut.refresh(force: true)

        // Then
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "10.9.2")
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
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "11.0")
    }

    @Test func test_refresh_when_last_success_is_under_five_minutes_old_then_skips_the_remote_so_foregrounds_do_not_spam_it() async {
        // Given
        let sut = makeSUT()
        await sut.refresh()

        // When
        clock.advance(by: 5 * 60 - 1)
        let failureWithinInterval = await sut.refresh()
        let invocationsWithinInterval = remote.invocations.count
        clock.advance(by: 1)
        await sut.refresh()

        // Then
        #expect(failureWithinInterval == nil)
        #expect(invocationsWithinInterval == 1)
        #expect(remote.invocations.count == 2)
    }

    @Test func test_refresh_when_last_fetch_failed_then_calls_the_remote_again_so_a_failure_is_retried_on_next_foreground() async {
        // Given
        let sut = makeSUT()
        remote.whenLoadingConfig(thenReturn: .failure(NetworkError.unacceptableStatusCode(statusCode: 500)))
        await sut.refresh()

        // When
        await sut.refresh()

        // Then
        #expect(remote.invocations.count == 2)
    }

    @Test func test_refresh_when_forced_within_five_minutes_of_a_success_then_calls_the_remote_so_the_debug_panel_can_fetch_now() async {
        // Given
        let sut = makeSUT()
        await sut.refresh()

        // When
        await sut.refresh(force: true)

        // Then
        #expect(remote.invocations.count == 2)
    }

    @Test func test_refresh_when_clock_is_set_back_before_the_last_success_then_calls_the_remote_so_fetches_never_stall() async {
        // Given
        let sut = makeSUT()
        await sut.refresh()

        // When
        clock.advance(by: -60)
        await sut.refresh()

        // Then
        #expect(remote.invocations.count == 2)
    }

    @Test(arguments: [
        (Result<RemoteConfigValues, Error>.failure(WordPressApiError.unknown(code: "unknown_identifier", message: "Unknown app identifier.")),
         RemoteConfigFetchFailure.unknownIdentifier),
        (.failure(WordPressApiError.unknown(code: "rest_no_route", message: "No route.")), .apiError(code: "rest_no_route")),
        (.failure(NetworkError.unacceptableStatusCode(statusCode: 500)), .httpStatus(500)),
        (.failure(NetworkError.notFound()), .httpStatus(404)),
        (.failure(MobileConfigRemoteError.missingConfig), .decoding),
        (.failure(URLError(.notConnectedToInternet)), .other)
    ])
    func test_refresh_when_fetch_fails_then_returns_reason_so_failures_can_be_tracked(
        result: Result<RemoteConfigValues, Error>,
        expectedFailure: RemoteConfigFetchFailure
    ) async {
        // Given
        let sut = makeSUT()
        remote.whenLoadingConfig(thenReturn: result)

        // When
        let failure = await sut.refresh()

        // Then
        #expect(failure == expectedFailure)
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "10.9.2")
    }

    // MARK: - Saved copy

    @Test func test_init_when_saved_copy_is_from_the_same_version_then_restores_it_so_launch_reads_last_fetched_values() async {
        // Given
        remote.whenLoadingConfig(thenReturn: .success(Constants.fetchedConfig))
        await makeSUT().refresh()

        // When
        let sut = makeSUT()

        // Then
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "11.0")
    }

    @Test func test_init_when_saved_copy_is_from_another_version_then_discards_it_so_values_never_leak_across_app_versions() async {
        // Given
        remote.whenLoadingConfig(thenReturn: .success(Constants.fetchedConfig))
        await makeSUT().refresh()

        // When
        let sut = makeSUT(marketingVersion: "99.9")

        // Then
        #expect(sut.value(for: .pushNotificationsMinWooVersion) == "10.9.2")
        #expect(sut.fetchedConfig == nil)
    }
}

private extension RemoteConfigServiceTests {
    enum Constants {
        static let identifier = "com.automattic.woocommerce"
        static let marketingVersion = "26.2"
        static let fetchedConfig: RemoteConfigValues = ["push_notifications_min_woo_version": .string("11.0")]
    }

    func makeSUT(remote: MobileConfigRemoteProtocol? = nil,
                 marketingVersion: String = Constants.marketingVersion,
                 hasOverrideStore: Bool = true) -> RemoteConfigService {
        RemoteConfigService(remote: remote ?? self.remote,
                            identifier: Constants.identifier,
                            fetchedStore: FetchedConfigStore(marketingVersion: marketingVersion, userDefaults: userDefaults),
                            overrideStore: hasOverrideStore ? overrideStore : nil,
                            currentDate: { [clock] in clock.now })
    }
}

private final class TestClock: Sendable {
    private let date = Mutex(Date(timeIntervalSince1970: 0))

    var now: Date {
        date.withLock { $0 }
    }

    func advance(by interval: TimeInterval) {
        date.withLock { $0 += interval }
    }
}

/// One key per row of the shared test response, typed as its name says.
private enum ContractKeys {
    static let knownString = AnyRemoteConfigKey(RemoteConfigKey(wireName: "known_string", defaultValue: "default"))
    static let knownInt = AnyRemoteConfigKey(RemoteConfigKey(wireName: "known_int", defaultValue: Int32(-1)))
    static let knownDouble = AnyRemoteConfigKey(RemoteConfigKey(wireName: "known_double", defaultValue: -1.0))
    static let knownBool = AnyRemoteConfigKey(RemoteConfigKey(wireName: "known_bool", defaultValue: false))
    static let intGivenFraction = AnyRemoteConfigKey(RemoteConfigKey(wireName: "int_given_fraction", defaultValue: Int32(-1)))
    static let stringGivenNumber = AnyRemoteConfigKey(RemoteConfigKey(wireName: "string_given_number", defaultValue: "default"))
    static let stringGivenBool = AnyRemoteConfigKey(RemoteConfigKey(wireName: "string_given_bool", defaultValue: "default"))
    static let boolGivenString = AnyRemoteConfigKey(RemoteConfigKey(wireName: "bool_given_string", defaultValue: false))
    static let boolGivenNumber = AnyRemoteConfigKey(RemoteConfigKey(wireName: "bool_given_number", defaultValue: false))
    static let intGivenBool = AnyRemoteConfigKey(RemoteConfigKey(wireName: "int_given_bool", defaultValue: Int32(-1)))
    static let intGivenString = AnyRemoteConfigKey(RemoteConfigKey(wireName: "int_given_string", defaultValue: Int32(-1)))
    static let intGivenWholeFloat = AnyRemoteConfigKey(RemoteConfigKey(wireName: "int_given_whole_float", defaultValue: Int32(-1)))
    static let intOutOfRange = AnyRemoteConfigKey(RemoteConfigKey(wireName: "int_out_of_range", defaultValue: Int32(-1)))
    static let doubleGivenString = AnyRemoteConfigKey(RemoteConfigKey(wireName: "double_given_string", defaultValue: -1.0))
    static let nullValue = AnyRemoteConfigKey(RemoteConfigKey(wireName: "null_value", defaultValue: "default"))
    static let futureArray = AnyRemoteConfigKey(RemoteConfigKey(wireName: "future_array", defaultValue: "default"))
    static let futureObject = AnyRemoteConfigKey(RemoteConfigKey(wireName: "future_object", defaultValue: "default"))
}
