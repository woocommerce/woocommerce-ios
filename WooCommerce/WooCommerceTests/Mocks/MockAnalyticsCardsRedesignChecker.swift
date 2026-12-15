@testable import WooCommerce

final class MockAnalyticsCardsRedesignChecker: AnalyticsCardsRedesignCheckerProtocol {
    var isEnabled: Bool
    private(set) var refreshCallCount = 0

    init(isEnabled: Bool) {
        self.isEnabled = isEnabled
    }

    @MainActor
    func refresh() async {
        refreshCallCount += 1
    }
}
