import Foundation
import Combine
import struct Yosemite.SiteSetting
import enum Yosemite.Plugin
import struct Yosemite.SystemPlugin
import protocol Yosemite.PluginsServiceProtocol
import protocol Yosemite.PointOfSaleSettingsServiceProtocol
import struct Yosemite.POSReceiptInformation
import Observation
import protocol Storage.GRDBManagerProtocol
import protocol Yosemite.POSCatalogSyncCoordinatorProtocol
import class Yosemite.POSCatalogSettingsService

@MainActor
protocol POSSettingsControllerProtocol {
    var securityController: POSSecuritySettingsController? { get }
    var connectedCardReader: CardPresentPaymentCardReader? { get }
    var storeViewModel: POSSettingsStoreViewModel { get }
    var paymentsViewModel: POSSettingsPaymentsViewModel { get }
    var paymentMethodPreferences: POSPaymentMethodPreferencesModel { get }
    var localCatalogViewModel: POSSettingsLocalCatalogViewModel? { get }
    var isLocalCatalogEligible: Bool { get }

    /// Owns receipt-printer discovery and connection. `nil` when the printer feature flag is off,
    /// which also hides the Receipt printers section in hardware settings.
    var printerConnectionController: POSPrinterConnectionController? { get }
}

extension POSSettingsControllerProtocol {
    var securityController: POSSecuritySettingsController? { nil }
}

@MainActor
@Observable final class PointOfSaleSettingsController: POSSettingsControllerProtocol {
    private(set) var connectedCardReader: CardPresentPaymentCardReader?
    private var cancellables: AnyCancellable?

    private(set) var securityController: POSSecuritySettingsController?
    let storeViewModel: POSSettingsStoreViewModel
    let paymentsViewModel: POSSettingsPaymentsViewModel
    let paymentMethodPreferences: POSPaymentMethodPreferencesModel
    let localCatalogViewModel: POSSettingsLocalCatalogViewModel?
    let isLocalCatalogEligible: Bool
    let printerConnectionController: POSPrinterConnectionController?

    init(siteID: Int64,
         settingsService: PointOfSaleSettingsServiceProtocol,
         cardPresentPaymentService: CardPresentPaymentFacade,
         pluginsService: PluginsServiceProtocol,
         defaultSiteName: String?,
         siteSettings: [SiteSetting],
         grdbManager: GRDBManagerProtocol?,
         catalogSyncCoordinator: POSCatalogSyncCoordinatorProtocol?,
         isLocalCatalogEligible: Bool,
         receiptSettingsAdminURL: String,
         analytics: POSAnalyticsProviding,
         paymentSettings: POSPaymentSettingsServiceProtocol = POSPaymentSettingsService(),
         printerConnectionController: POSPrinterConnectionController? = nil) {
        self.storeViewModel = POSSettingsStoreViewModel(siteID: siteID,
                                                        settingsService: settingsService,
                                                        pluginsService: pluginsService,
                                                        defaultSiteName: defaultSiteName,
                                                        siteSettings: siteSettings,
                                                        receiptSettingsAdminURL: receiptSettingsAdminURL)
        let paymentMethodPreferences = POSPaymentMethodPreferencesModel(siteID: siteID, paymentSettings: paymentSettings)
        self.paymentMethodPreferences = paymentMethodPreferences
        self.paymentsViewModel = POSSettingsPaymentsViewModel(paymentSettings: paymentSettings,
                                                              methodPreferences: paymentMethodPreferences,
                                                              analytics: analytics)
        self.isLocalCatalogEligible = isLocalCatalogEligible

        if let catalogSyncCoordinator, let grdbManager {
            self.localCatalogViewModel = POSSettingsLocalCatalogViewModel(
                siteID: siteID,
                catalogSettingsService: POSCatalogSettingsService(grdbManager: grdbManager),
                catalogSyncCoordinator: catalogSyncCoordinator
            )
        } else {
            self.localCatalogViewModel = nil
        }

        self.printerConnectionController = printerConnectionController

        observeCardReader(from: cardPresentPaymentService)
    }

    func configureSecurity(store: POSPINManaging, session: POSAccessSession, lockSettings: POSLockSettings) {
        securityController = POSSecuritySettingsController(store: store, session: session, lockSettings: lockSettings)
    }

    private func observeCardReader(from service: CardPresentPaymentFacade) {
        cancellables = service.readerConnectionStatusPublisher
            .sink(receiveValue: { [weak self] connectionStatus in
                guard let self else { return }
                let cardReader: CardPresentPaymentCardReader?
                switch connectionStatus {
                case .connected(let reader), .reconnecting(let reader):
                    cardReader = reader
                default:
                    cardReader = nil
                }
                connectedCardReader = cardReader
            })
    }
}

#if DEBUG
@MainActor
final class POSSettingsPreviewController: POSSettingsControllerProtocol {
    var connectedCardReader: CardPresentPaymentCardReader? = CardPresentPaymentCardReader(
        name: "WisePad 3",
        batteryLevel: 0.75,
        softwareVersion: "2.0.1.23"
    )

    var storeViewModel = POSSettingsStoreViewModel(siteID: 123,
                                                                              settingsService: MockPointOfSaleSettingsService(),
                                                                              pluginsService: PluginsServicePreview(),
                                                                              defaultSiteName: "Sample Store",
                                                                              siteSettings: [],
                                                                              receiptSettingsAdminURL: "")

    let paymentMethodPreferences = POSPaymentMethodPreferencesModel(siteID: 123, paymentSettings: POSPaymentSettingsPreviewService())

    lazy var paymentsViewModel = POSSettingsPaymentsViewModel(paymentSettings: POSPaymentSettingsPreviewService(),
                                                              methodPreferences: paymentMethodPreferences,
                                                              analytics: EmptyPOSAnalytics())

    var localCatalogViewModel: POSSettingsLocalCatalogViewModel?

    var printerConnectionController: POSPrinterConnectionController?

    var isLocalCatalogEligible: Bool {
        localCatalogViewModel != nil
    }

    static func withPrinter() -> POSSettingsPreviewController {
        let controller = POSSettingsPreviewController()
        controller.printerConnectionController = POSPrinterConnectionController(service: POSReceiptPrinterPreviewService(), analytics: EmptyPOSAnalytics())
        return controller
    }
}

final class MockPointOfSaleSettingsService: PointOfSaleSettingsServiceProtocol {
    func retrievePointOfSaleSettings() async throws -> POSReceiptInformation {
        return .empty
    }
}

/// Keeps the settings in memory so previews don't write to the device's app settings.
final class POSPaymentSettingsPreviewService: POSPaymentSettingsServiceProtocol {
    private(set) var isPaymentSuccessSoundEnabled = true
    private var paymentMethodPreferences = POSPaymentMethodPreferences()

    func setPaymentSuccessSoundEnabled(_ isEnabled: Bool) {
        isPaymentSuccessSoundEnabled = isEnabled
    }

    func paymentMethodPreferences(for siteID: Int64) -> POSPaymentMethodPreferences {
        paymentMethodPreferences
    }

    func setPaymentMethodPreferences(_ preferences: POSPaymentMethodPreferences, for siteID: Int64) {
        paymentMethodPreferences = preferences
    }
}

final class PluginsServicePreview: PluginsServiceProtocol {
    func loadPluginInStorage(siteID: Int64, plugin: Plugin, isActive: Bool?) -> SystemPlugin? {
        return SystemPlugin(siteID: 1234,
                            plugin: "",
                            name: "",
                            version: "",
                            versionLatest: "",
                            url: "",
                            authorName: "",
                            authorUrl: "",
                            networkActivated: false,
                            active: true)
    }
}
#endif
