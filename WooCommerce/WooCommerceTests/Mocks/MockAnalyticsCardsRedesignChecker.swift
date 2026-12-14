@testable import WooCommerce

final class MockAnalyticsCardsRedesignChecker: AnalyticsCardsRedesignCheckerProtocol {
    var isEnabledResult: Bool

    init(isEnabled: Bool) {
        self.isEnabledResult = isEnabled
    }

    @MainActor
    func isEnabled() async -> Bool {
        isEnabledResult
    }
}
