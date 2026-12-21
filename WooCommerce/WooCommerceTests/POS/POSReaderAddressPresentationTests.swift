import Foundation
import PointOfSale
import Testing
@testable import WooCommerce

@MainActor
struct POSReaderAddressPresentationTests {
    @Test(arguments: [false, true], [false, true])
    func test_address_alert_uses_in_app_web_view_when_roles_or_store_require_it(rolesEnabled: Bool, usesWebView: Bool) throws {
        // Given
        let url = try #require(URL(string: "https://example.com/wp-admin"))
        let featureFlags = MockFeatureFlagService()
        featureFlags.isFeatureFlagEnabledReturnValue[.pointOfSaleRoles] = rolesEnabled
        let bluetoothProvider = CardPresentPaymentBluetoothReaderConnectionAlertsProvider(featureFlags: featureFlags)
        let tapToPayProvider = CardPresentPaymentTapToPayReaderConnectionAlertsProvider(featureFlags: featureFlags)

        // When
        let bluetoothEvent = bluetoothProvider.connectingFailedIncompleteAddress(wcSettingsAdminURL: url,
                                                                                showsInAuthenticatedWebView: usesWebView,
                                                                                openWCSettings: nil,
                                                                                retrySearch: {},
                                                                                cancelSearch: {})
        let tapToPayEvent = tapToPayProvider.connectingFailedIncompleteAddress(wcSettingsAdminURL: url,
                                                                               showsInAuthenticatedWebView: usesWebView,
                                                                               openWCSettings: nil,
                                                                               retrySearch: {},
                                                                               cancelSearch: {})

        // Then
        for event in [bluetoothEvent, tapToPayEvent] {
            guard case .connectingFailedUpdateAddress(let settingsURL, let opensInApp, _, _) = event else {
                Issue.record("Expected an address alert.")
                continue
            }
            #expect(settingsURL == url)
            #expect(opensInApp == (rolesEnabled || usesWebView))
        }
    }
}
