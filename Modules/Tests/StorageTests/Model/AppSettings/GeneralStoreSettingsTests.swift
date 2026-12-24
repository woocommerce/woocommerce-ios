import XCTest
@testable import Storage

final class GeneralStoreSettingsTests: XCTestCase {
    func test_basic_encoding_decoding() throws {
        let expected = GeneralStoreSettings(
            isTelemetryAvailable: true,
            telemetryLastReportedTime: .init(),
            areSimplePaymentTaxesEnabled: true,
            preferredInPersonPaymentGateway: "woocommerce-payments",
            isInPersonPaymentsSetupNoticeDismissed: true,
            requiresHTTPSConfigurationUpdate: true,
            lastHTTPSConfigurationWarningDismissedDate: .init(timeIntervalSince1970: 123))
        let encoded = try JSONEncoder().encode(expected)
        let decoded = try JSONDecoder().decode(GeneralStoreSettings.self, from: encoded)
        XCTAssertEqual(expected, decoded)
    }

    func test_decoding_when_setup_notice_dismissal_is_missing_then_it_is_not_dismissed() throws {
        // Given
        let storedBeforeDismissalExisted = Data("{}".utf8)

        // When
        let decoded = try JSONDecoder().decode(GeneralStoreSettings.self, from: storedBeforeDismissalExisted)

        // Then
        XCTAssertFalse(decoded.isInPersonPaymentsSetupNoticeDismissed)
    }
}
