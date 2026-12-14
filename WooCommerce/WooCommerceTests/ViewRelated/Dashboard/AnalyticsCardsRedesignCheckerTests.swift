import Testing
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.timeLimit(.minutes(5)))
struct AnalyticsCardsRedesignCheckerTests {
    @Test(arguments: [
        (remoteValue: true, expected: true),
        (remoteValue: false, expected: false),
        // `nil` gets no stubbed answer, so the mock returns the caller's default, like a failed fetch.
        (remoteValue: nil, expected: false)
    ] as [(remoteValue: Bool?, expected: Bool)])
    func test_isEnabled_when_remote_flag_resolves_then_returns_its_value_or_off(remoteValue: Bool?, expected: Bool) async {
        // Given
        let stores = MockStoresManager(sessionManager: .testingInstance)
        if let remoteValue {
            stores.resolveRemoteFeatureFlag(returning: remoteValue)
        }
        let checker = AnalyticsCardsRedesignChecker(stores: stores)

        // When
        let isEnabled = await checker.isEnabled()

        // Then
        #expect(isEnabled == expected)
    }
}
