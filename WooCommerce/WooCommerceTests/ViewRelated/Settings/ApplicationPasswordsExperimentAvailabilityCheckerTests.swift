import XCTest
@testable import WooCommerce

final class ApplicationPasswordsExperimentAvailabilityCheckerTests: XCTestCase {
    func test_when_wpcom_authenticated_then_isAvailable_returns_true() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true, isWPCom: true))

        // When
        let availabilityChecker = ApplicationPasswordsExperimentAvailabilityChecker(stores: stores)

        // Then
        XCTAssertTrue(availabilityChecker.isAvailable)
    }

    func test_when_not_wpcom_authenticated_then_isAvailable_returns_false() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true, isWPCom: false))

        // When
        let availabilityChecker = ApplicationPasswordsExperimentAvailabilityChecker(stores: stores)

        // Then
        XCTAssertFalse(availabilityChecker.isAvailable)
    }
}
