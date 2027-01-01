import Foundation
@testable import WooCommerce

@MainActor
final class MockPluginVersionChecker: PluginVersionCheckerProtocol {
    var result: Result<PluginVersionResult, Error> = .success(.compatible)
    var onCheckCompatibility: (@MainActor () -> Void)?

    func checkCompatibility() async throws -> PluginVersionResult {
        onCheckCompatibility?()
        return try result.get()
    }
}
