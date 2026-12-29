import Testing
import Foundation
@testable import PointOfSale
@testable import Yosemite
import Storage

@MainActor
struct POSSettingsControllerTests {
    private let mockSettingsService = MockPointOfSaleSettingsService()
    private let mockCardPresentPaymentService = MockCardPresentPaymentService()
    private let mockPluginService = MockPluginsService()
    private let sampleSiteID: Int64 = 123

    @Test func connectedCardReader_initially_nil() async throws {
        // Given
        let sut = PointOfSaleSettingsController(siteID: sampleSiteID,
                                                settingsService: mockSettingsService,
                                                cardPresentPaymentService: mockCardPresentPaymentService,
                                                pluginsService: mockPluginService,
                                                defaultSiteName: "Test Store",
                                                siteSettings: [],
                                                grdbManager: nil,
                                                catalogSyncCoordinator: nil,
                                                isLocalCatalogEligible: true,
                                                receiptSettingsAdminURL: "",
                                                analytics: MockPOSAnalytics())

        // When
        let cardReader = sut.connectedCardReader

        // Then
        #expect(cardReader == nil)
    }

    @Test func cardReader_observation_updates_connectedCardReader() async throws {
        // Given
        let mockService = MockCardPresentPaymentService()
        let sut = PointOfSaleSettingsController(siteID: sampleSiteID,
                                                settingsService: mockSettingsService,
                                                cardPresentPaymentService: mockService,
                                                pluginsService: mockPluginService,
                                                defaultSiteName: "Test Store",
                                                siteSettings: [],
                                                grdbManager: nil,
                                                catalogSyncCoordinator: nil,
                                                isLocalCatalogEligible: true,
                                                receiptSettingsAdminURL: "",
                                                analytics: MockPOSAnalytics())

        // Initially nil
        #expect(sut.connectedCardReader == nil)

        // When
        let cardReader = CardPresentPaymentCardReader(name: "WisePad 3", batteryLevel: 0.75)
        mockService.connectedReader = cardReader

        // Then
        #expect(sut.connectedCardReader?.name == "WisePad 3")
        #expect(sut.connectedCardReader?.batteryLevel == 0.75)
    }

    @Test func cardReader_reconnecting_provides_reader_info() async throws {
        // Given
        let mockService = MockCardPresentPaymentService()
        let sut = PointOfSaleSettingsController(siteID: sampleSiteID,
                                                settingsService: mockSettingsService,
                                                cardPresentPaymentService: mockService,
                                                pluginsService: mockPluginService,
                                                defaultSiteName: "Test Store",
                                                siteSettings: [],
                                                grdbManager: nil,
                                                catalogSyncCoordinator: nil,
                                                isLocalCatalogEligible: true,
                                                receiptSettingsAdminURL: "",
                                                analytics: MockPOSAnalytics())

        // When
        let cardReader = CardPresentPaymentCardReader(name: "WisePad 3", batteryLevel: 0.75)
        mockService.connectionStatus = .reconnecting(cardReader)

        // Then
        #expect(sut.connectedCardReader?.name == "WisePad 3")
        #expect(sut.connectedCardReader?.batteryLevel == 0.75)
    }

    @Test func test_init_when_stores_have_different_payment_methods_then_loads_the_ones_for_its_store() {
        // Given
        let currentStorePreferences = POSPaymentMethodPreferences(disabledNonCardMethods: [.cash])
        let paymentSettings = MockPOSPaymentSettingsService()
        paymentSettings.paymentMethodPreferencesBySite = [
            sampleSiteID: currentStorePreferences,
            456: POSPaymentMethodPreferences(isCardEnabled: false)
        ]

        // When
        let sut = PointOfSaleSettingsController(siteID: sampleSiteID,
                                                settingsService: mockSettingsService,
                                                cardPresentPaymentService: mockCardPresentPaymentService,
                                                pluginsService: mockPluginService,
                                                defaultSiteName: "Test Store",
                                                siteSettings: [],
                                                grdbManager: nil,
                                                catalogSyncCoordinator: nil,
                                                isLocalCatalogEligible: true,
                                                receiptSettingsAdminURL: "",
                                                analytics: MockPOSAnalytics(),
                                                paymentSettings: paymentSettings)

        // Then
        #expect(sut.paymentMethodPreferences.preferences == currentStorePreferences)
    }
}

@MainActor
private final class MockPointOfSaleSettingsService: PointOfSaleSettingsServiceProtocol {
    let siteID: Int64 = 123
    var retrievePointOfSaleSettingsWasCalled = false
    var retrievePointOfSaleSettingsResult: Result<POSReceiptInformation, Error> = .success(.empty)

    func retrievePointOfSaleSettings() async throws -> POSReceiptInformation {
        retrievePointOfSaleSettingsWasCalled = true
        switch retrievePointOfSaleSettingsResult {
        case .success(let receiptInfo):
            return receiptInfo
        case .failure(let error):
            throw error
        }
    }
}

final class MockPOSSettingsController: POSSettingsControllerProtocol {
    var connectedCardReader: CardPresentPaymentCardReader? = nil
    var storeViewModel = POSSettingsStoreViewModel(siteID: 123,
                                                                              settingsService: MockPointOfSaleSettingsService(),
                                                                              pluginsService: MockPluginsService(),
                                                                              defaultSiteName: "Sample Store",
                                                                              siteSettings: [],
                                                                              receiptSettingsAdminURL: "")
    var paymentMethodPreferences = POSPaymentMethodPreferencesModel(siteID: 123, paymentSettings: MockPOSPaymentSettingsService())
    lazy var paymentsViewModel = POSSettingsPaymentsViewModel(paymentSettings: MockPOSPaymentSettingsService(),
                                                              methodPreferences: paymentMethodPreferences,
                                                              analytics: MockPOSAnalytics())
    var localCatalogViewModel: POSSettingsLocalCatalogViewModel?
    var printerConnectionController: POSPrinterConnectionController?
    var isLocalCatalogEligible = true
}
