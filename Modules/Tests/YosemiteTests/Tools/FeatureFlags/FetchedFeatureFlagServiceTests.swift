import Experiments
import Foundation
import Synchronization
import Testing
@testable import Networking
@testable import Yosemite

@Suite(.timeLimit(.minutes(5)))
struct FetchedFeatureFlagServiceTests {
    private let anonymousRemote = MockFeatureFlagValuesRemote()
    private let accountRemote = MockFeatureFlagValuesRemote()
    private let clock = TestClock()
    private let failures = AsyncStream.makeStream(of: RemoteConfigFetchFailure.self)
    private let userDefaults: UserDefaults
    private let overrideStore: UserDefaultsFeatureFlagOverrideStore

    init() throws {
        userDefaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        overrideStore = UserDefaultsFeatureFlagOverrideStore(userDefaults: userDefaults)
    }

    // MARK: - Resolution

    @Test func test_isFeatureFlagEnabled_when_nothing_fetched_then_returns_the_default_so_reads_never_wait_for_network() {
        // When
        let sut = makeSUT()

        // Then
        #expect(sut.isFeatureFlagEnabled(.null) == true)
        #expect(anonymousRemote.invocationCount == 0)
    }

    @Test func test_isFeatureFlagEnabled_when_server_turns_a_default_on_flag_off_then_returns_false_so_it_works_as_a_kill_switch() async {
        // Given
        let sut = makeSUT()
        anonymousRemote.whenLoading(thenReturn: .success(Constants.flagOff))

        // When
        await sut.refresh()

        // Then
        #expect(sut.isFeatureFlagEnabled(.null) == false)
    }

    @Test func test_isFeatureFlagEnabled_when_server_turns_the_analytics_cards_redesign_on_then_returns_true_so_it_can_roll_out() async {
        // Given
        let sut = makeSUT()
        let valueBeforeRollout = sut.isFeatureFlagEnabled(.analyticsCardsRedesign)
        anonymousRemote.whenLoading(thenReturn: .success(["woo_analytics_cards_redesign": true]))

        // When
        await sut.refresh()

        // Then
        #expect(valueBeforeRollout == false)
        #expect(sut.isFeatureFlagEnabled(.analyticsCardsRedesign) == true)
    }

    @Test func test_isFeatureFlagEnabled_when_flags_are_not_migrated_then_ignores_their_real_server_keys_so_their_values_do_not_change() async {
        // Given
        let serverKeys: [FeatureFlag: String] = [
            .pointOfSale: "woo_pos",
            .pointOfSaleScanToPay: "woo_pos_scan_to_pay",
            .selfDrivenPushToken: "woo_self_driven_push_notifications_m1"
        ]
        let defaults = DefaultFeatureFlagService()
        let sut = makeSUT()
        let flipped = Dictionary(uniqueKeysWithValues: serverKeys.map { ($0.value, !defaults.isFeatureFlagEnabled($0.key)) })
        anonymousRemote.whenLoading(thenReturn: .success(flipped))

        // When
        await sut.refresh()

        // Then
        for (flag, key) in serverKeys {
            #expect(sut.isFeatureFlagEnabled(flag) == defaults.isFeatureFlagEnabled(flag), "If you moved `\(flag)`, remove it from this test.")
            #expect(RemoteFeatureFlag(rawValue: key) != nil, "The old flag is gone: give `\(flag)` the key `\(key)` and remove it from this test.")
        }
    }

    @Test func test_isFeatureFlagEnabled_when_override_is_set_then_beats_the_fetched_value_so_testers_can_force_either_path() async {
        // Given
        let sut = makeSUT()
        anonymousRemote.whenLoading(thenReturn: .success(Constants.flagOff))
        await sut.refresh()

        // When
        overrideStore.setOverrideValue(true, for: .null)

        // Then
        #expect(sut.isFeatureFlagEnabled(.null) == true)
    }

    @Test func test_isFeatureFlagEnabled_when_there_is_no_override_store_then_ignores_overrides_so_App_Store_builds_use_server_values() async {
        // Given
        let sut = makeSUT(hasOverrideStore: false)
        anonymousRemote.whenLoading(thenReturn: .success(Constants.flagOff))
        await sut.refresh()

        // When
        overrideStore.setOverrideValue(true, for: .null)

        // Then
        #expect(sut.isFeatureFlagEnabled(.null) == false)
    }

    @Test func test_isFeatureFlagEnabled_when_a_later_success_omits_a_key_then_returns_the_default_so_the_server_can_retract_values() async {
        // Given
        let sut = makeSUT()
        anonymousRemote.whenLoading(thenReturn: .success(Constants.flagOff))
        await sut.refresh()
        anonymousRemote.whenLoading(thenReturn: .success([:]))
        clock.advance(by: Constants.throttle)

        // When
        await sut.refresh()

        // Then
        #expect(sut.isFeatureFlagEnabled(.null) == true)
    }

    // MARK: - Saved values

    @Test func test_init_when_flags_were_fetched_before_then_reads_them_without_fetching_so_cold_launch_uses_server_values() async {
        // Given
        anonymousRemote.whenLoading(thenReturn: .success(Constants.flagOff))
        await makeSUT().refresh()

        // When
        let sut = makeSUT()

        // Then
        #expect(sut.isFeatureFlagEnabled(.null) == false)
        #expect(anonymousRemote.invocationCount == 1)
    }

    @Test func test_refresh_when_fetch_fails_then_keeps_saved_values_so_a_bad_network_never_resets_flags() async {
        // Given
        anonymousRemote.whenLoading(thenReturn: .success(Constants.flagOff))
        await makeSUT().refresh()
        let sut = makeSUT()
        anonymousRemote.whenLoading(thenReturn: .failure(Constants.serverError))

        // When
        await sut.refresh()

        // Then
        #expect(sut.isFeatureFlagEnabled(.null) == false)
        #expect(makeSUT().isFeatureFlagEnabled(.null) == false)
    }

    // MARK: - Refresh

    @Test func test_refresh_when_last_success_is_under_five_minutes_old_then_skips_the_remote_so_foregrounds_do_not_spam_it() async {
        // Given
        let sut = makeSUT()
        await sut.refresh()

        // When
        clock.advance(by: Constants.throttle - 1)
        await sut.refresh()
        let invocationsWithinInterval = anonymousRemote.invocationCount
        clock.advance(by: 1)
        await sut.refresh()

        // Then
        #expect(invocationsWithinInterval == 1)
        #expect(anonymousRemote.invocationCount == 2)
    }

    @Test func test_refresh_when_last_fetch_failed_then_calls_the_remote_again_so_a_failure_is_retried_on_next_foreground() async {
        // Given
        let sut = makeSUT()
        anonymousRemote.whenLoading(thenReturn: .failure(Constants.serverError))
        await sut.refresh()

        // When
        await sut.refresh()

        // Then
        #expect(anonymousRemote.invocationCount == 2)
    }

    @Test func test_refresh_when_clock_is_set_back_before_the_last_success_then_calls_the_remote_so_fetches_never_stall() async {
        // Given
        let sut = makeSUT()
        await sut.refresh()

        // When
        clock.advance(by: -60)
        await sut.refresh()

        // Then
        #expect(anonymousRemote.invocationCount == 2)
    }

    @Test func test_refresh_when_the_login_fetch_is_running_then_joins_it_so_launch_sends_one_request() async {
        // Given
        let sut = makeSUT()
        let (gate, gateContinuation) = AsyncStream.makeStream(of: Void.self)
        accountRemote.onLoad = { [accountRemote] in
            guard accountRemote.invocationCount == 1 else {
                return
            }
            for await _ in gate { break }
        }
        sut.startLoggedInState(network: MockNetwork())

        // When
        let refresh = Task { await sut.refresh() }
        // Lets `refresh` arrive during the login fetch; a late one is throttled, so it can't fail the test.
        try? await Task.sleep(for: .milliseconds(200))
        gateContinuation.yield()
        _ = await refresh.value

        // Then
        #expect(accountRemote.invocationCount == 1)
    }

    @Test(arguments: [
        (Constants.serverError as Error, RemoteConfigFetchFailure.httpStatus(500)),
        (WordPressApiError.unknown(code: "rest_no_route", message: "No route."), .apiError(code: "rest_no_route")),
        (URLError(.notConnectedToInternet), .other)
    ])
    func test_refresh_when_fetch_fails_then_reports_config_failure_reason_so_only_server_errors_are_tracked(
        error: Error,
        expectedFailure: RemoteConfigFetchFailure
    ) async {
        // Given
        let sut = makeSUT()
        anonymousRemote.whenLoading(thenReturn: .failure(error))

        // When
        await sut.refresh()

        // Then
        #expect(await reportedFailures() == [expectedFailure])
    }

    @Test func test_startLoggedInState_when_its_fetch_fails_then_reports_it_without_a_refresh_so_login_failures_are_tracked() async {
        // Given
        let sut = makeSUT()
        accountRemote.whenLoading(thenReturn: .failure(Constants.serverError))

        // When
        sut.startLoggedInState(network: MockNetwork())

        // Then
        #expect(await failures.stream.first { _ in true } == .httpStatus(500))
    }

    @Test func test_refresh_when_one_server_value_is_not_a_bool_then_reports_decoding_so_a_broken_payload_is_tracked() async {
        // Given
        let network = MockNetwork()
        network.simulateResponse(requestUrlSuffix: "mobile/feature-flags", filename: "feature-flags-non-bool-value")
        let remote = FeatureFlagRemote(network: network, userDefaults: userDefaults)
        let sut = makeSUT(makeRemote: { _ in remote })

        // When
        await sut.refresh()

        // Then
        #expect(await reportedFailures() == [.decoding])
    }

    // MARK: - Login state

    @Test func test_startLoggedInState_when_the_fetch_has_not_landed_then_keeps_the_saved_flags_so_launch_does_not_flip_them() async {
        // Given
        anonymousRemote.whenLoading(thenReturn: .success(Constants.flagOff))
        let sut = makeSUT()
        await sut.refresh()
        accountRemote.onLoad = { try? await Task.sleep(for: .seconds(10)) }

        // When
        sut.startLoggedInState(network: MockNetwork())

        // Then
        #expect(sut.isFeatureFlagEnabled(.null) == false)
    }

    @Test func test_startLoggedInState_when_anonymous_flags_were_just_fetched_then_fetches_the_account_flags_without_waiting_for_the_throttle() async {
        // Given
        let sut = makeSUT()
        await sut.refresh()
        accountRemote.whenLoading(thenReturn: .success(Constants.flagOff))

        // When
        sut.startLoggedInState(network: MockNetwork())
        await sut.refresh()

        // Then
        #expect(accountRemote.invocationCount == 1)
        #expect(sut.isFeatureFlagEnabled(.null) == false)
    }

    @Test func test_startLoggedOutState_when_the_fetch_has_not_landed_then_previous_account_values_are_gone_now_and_after_relaunch() async {
        // Given
        let sut = makeSUT()
        accountRemote.whenLoading(thenReturn: .success(Constants.flagOff))
        sut.startLoggedInState(network: MockNetwork())
        await sut.refresh()
        anonymousRemote.onLoad = { try? await Task.sleep(for: .seconds(10)) }

        // When
        sut.startLoggedOutState()

        // Then
        #expect(sut.isFeatureFlagEnabled(.null) == true)
        #expect(makeSUT().isFeatureFlagEnabled(.null) == true)
    }

    @Test func test_startLoggedOutState_when_the_account_fetch_finishes_later_then_its_flags_are_discarded() async {
        // Given
        let sut = makeSUT()
        sut.startLoggedInState(network: MockNetwork())
        await sut.refresh()
        clock.advance(by: Constants.throttle)
        accountRemote.whenLoading(thenReturn: .success(Constants.flagOff))
        // Logout happens while the account's fetch is still in flight.
        accountRemote.onLoad = { [sut] in
            sut.startLoggedOutState()
            await sut.refresh()
        }

        // When
        await sut.refresh()

        // Then
        #expect(accountRemote.invocationCount == 2)
        #expect(anonymousRemote.invocationCount == 1)
        #expect(sut.isFeatureFlagEnabled(.null) == true)
        #expect(makeSUT().isFeatureFlagEnabled(.null) == true)
    }
}

private extension FetchedFeatureFlagServiceTests {
    enum Constants {
        static let flagOff = [FeatureFlag.null.rawValue: false]
        static let serverError = NetworkError.unacceptableStatusCode(statusCode: 500)
        static let throttle: TimeInterval = 5 * 60
    }

    func makeSUT(makeRemote: (@Sendable (Network?) -> FeatureFlagRemoteProtocol)? = nil,
                 hasOverrideStore: Bool = true) -> FetchedFeatureFlagService {
        FetchedFeatureFlagService(makeRemote: makeRemote ?? { [anonymousRemote, accountRemote] in $0 == nil ? anonymousRemote : accountRemote },
                                  defaults: DefaultFeatureFlagService(),
                                  overrideStore: hasOverrideStore ? overrideStore : nil,
                                  userDefaults: userDefaults,
                                  currentDate: { [clock] in clock.now },
                                  onFetchFailed: { [failures] in failures.continuation.yield($0) })
    }

    /// Call after `refresh()`, which returns once the failure is reported.
    func reportedFailures() async -> [RemoteConfigFetchFailure] {
        failures.continuation.finish()
        return await failures.stream.reduce(into: []) { $0.append($1) }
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
