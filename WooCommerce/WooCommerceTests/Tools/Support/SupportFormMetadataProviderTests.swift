import Testing
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

@MainActor
struct SupportFormMetadataProviderTests {

    @Test
    func systemTags_when_payment_plugins_are_in_renamed_directories_then_reports_their_status() {
        // Given
        let sessionManager = SessionManager.makeForTesting(authenticated: true, defaultSite: .fake().copy(siteID: 123))
        let storageManager = MockStorageManager()
        [SitePlugin.fake().copy(siteID: 123, plugin: "woocommerce-payments-renamed/woocommerce-payments", status: .active, name: "WooPayments"),
         SitePlugin.fake().copy(siteID: 123, plugin: "stripe-renamed/woocommerce-gateway-stripe", status: .inactive, name: "Stripe")].forEach {
            storageManager.insertSampleSitePlugin(readOnlySitePlugin: $0)
        }
        let provider = SupportFormMetadataProvider(stores: MockStoresManager(sessionManager: sessionManager),
                                                   sessionManager: sessionManager,
                                                   storageManager: storageManager,
                                                   systemStatusReport: "")

        // When
        let tags = provider.systemTags()

        // Then
        #expect(tags.contains("woo_mobile_wcpay_installed_and_activated"))
        #expect(tags.contains("woo_mobile_stripe_installed_and_not_activated"))
    }

    // MARK: - Pre-fetched System Status Report

    @Test
    func systemFields_when_prefetched_report_provided_then_uses_prefetched_report() {
        // Given
        let sessionManager = SessionManager.makeForTesting(authenticated: true)
        let stores = MockStoresManager(sessionManager: sessionManager)
        let prefetchedReport = "### Pre-fetched System Status Report ###"
        let provider = SupportFormMetadataProvider(
            stores: stores,
            sessionManager: sessionManager,
            systemStatusReport: prefetchedReport
        )

        // When
        let fields = provider.systemFields()

        // Then
        let legacyLogsFieldID: Int64 = 22871957
        #expect(fields[legacyLogsFieldID] == prefetchedReport)
    }
}
