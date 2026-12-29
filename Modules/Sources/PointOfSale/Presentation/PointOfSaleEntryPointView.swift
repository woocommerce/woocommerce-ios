import SwiftUI
import class WooFoundation.WaitingTimeTracker
import UIKit
import protocol Storage.GRDBManagerProtocol
import protocol Yosemite.POSCatalogSyncCoordinatorProtocol
import protocol Yosemite.POSCartProductObserving
import class Yosemite.POSCartProductObserver
import class Yosemite.POSCatalogItemResolver
import protocol Yosemite.POSOrderListFetchStrategyFactoryProtocol
import protocol Yosemite.POSOrderServiceProtocol
import protocol Yosemite.POSRefundsServiceProtocol
import protocol Yosemite.POSReceiptServiceProtocol
import protocol Yosemite.POSSearchHistoryProviding
import protocol Yosemite.PluginsServiceProtocol
import class Yosemite.PointOfSaleFixedItemFetchStrategyFactory
import protocol Yosemite.PointOfSaleBarcodeScanServiceProtocol
import struct Yosemite.PointOfSaleCouponFetchStrategyFactory
import protocol Yosemite.PointOfSaleCouponServiceProtocol
import protocol Yosemite.PointOfSaleItemFetchStrategyFactoryProtocol
import class Yosemite.PointOfSaleItemService
import protocol Yosemite.PointOfSaleSettingsServiceProtocol
import struct Yosemite.SiteSetting
import protocol Yosemite.PointOfSaleCouponFetchStrategyFactoryProtocol
import protocol Yosemite.PointOfSaleItemServiceProtocol
import protocol Yosemite.ReceiptPrinterServiceProtocol

/// periphery: ignore - public in preparation of move to POS module
public struct PointOfSaleEntryPointView: View {
    @State private var posModel: PointOfSaleAggregateModel?
    @StateObject private var posModalManager = POSModalManager()
    @StateObject private var posSheetManager = POSSheetManager()
    @StateObject private var posCoverManager = POSFullScreenCoverManager()
    @State private var orderListModel: POSOrderListModel
    @State private var posEntryPointController: POSEntryPointController
    @Environment(\.posAccessSession) private var accessSession
    @Environment(\.posLaunchLockSettings) private var lockSettings
    @Environment(\.posLayoutScale) private var layoutScale
    @Environment(\.posRequestExit) private var requestExit
    @State private var onboardingGuideModel: POSOnboardingGuideModel
    @State private var posOpenedLoadTracker = WaitingTimeTracker(trackScenario: .pointOfSaleLoaded)

    private let onPointOfSaleModeActiveStateChange: ((Bool) -> Void)
    private let registerOnDismiss: (@escaping () -> Void) -> Bool
    private let itemsController: PointOfSaleItemsControllerProtocol
    private let purchasableItemsSearchController: PointOfSaleSearchingItemsControllerProtocol
    private let couponsController: PointOfSaleCouponsControllerProtocol
    private let couponsSearchController: PointOfSaleSearchingItemsControllerProtocol
    private let cardPresentPaymentService: CardPresentPaymentFacade
    private let refundSubmissionProcessor: POSRefundSubmissionProcessing
    private let orderController: PointOfSaleOrderControllerProtocol
    @State private var settingsController: PointOfSaleSettingsController
    private let collectOrderPaymentAnalyticsTracker: POSCollectOrderPaymentAnalyticsTracking
    private let searchHistoryService: POSSearchHistoryProviding
    private let popularPurchasableItemsController: PointOfSaleItemsControllerProtocol
    private let barcodeScanService: PointOfSaleBarcodeScanServiceProtocol
    private let receiptSender: POSReceiptSending
    private let siteTimezone: TimeZone
    private let services: POSDependencyProviding
    private let siteID: Int64
    private let catalogSyncCoordinator: POSCatalogSyncCoordinatorProtocol?
    private let cartProductObserver: POSCartProductObserving?
    private let isLocalCatalogEligible: Bool
    private let parkedCartsController: POSParkedCartsControllerProtocol?
    private let tapToPayAvailabilityChecker: POSTapToPayAvailabilityChecking?
    private let preferredConnectionMethod: CardReaderConnectionMethod
    private let receiptPrinter: ReceiptPrinterServiceProtocol?
    private let httpsConfigurationNotice: POSHTTPSConfigurationNotice?

    /// periphery: ignore - public in preparation of move to POS module
    public init(siteID: Int64,
         itemFetchStrategyFactory: PointOfSaleItemFetchStrategyFactoryProtocol,
         popularItemFetchStrategyFactory: PointOfSaleItemFetchStrategyFactoryProtocol,
         couponProvider: PointOfSaleCouponServiceProtocol,
         couponFetchStrategyFactory: PointOfSaleCouponFetchStrategyFactoryProtocol,
         orderListFetchStrategyFactory: POSOrderListFetchStrategyFactoryProtocol,
         orderService: POSOrderServiceProtocol,
         refundsService: POSRefundsServiceProtocol,
         refundSubmissionProcessor: POSRefundSubmissionProcessing,
         onPointOfSaleModeActiveStateChange: @escaping ((Bool) -> Void),
         cardPresentPaymentService: CardPresentPaymentFacade,
         receiptService: POSReceiptServiceProtocol,
         pluginsService: PluginsServiceProtocol,
         settingsService: PointOfSaleSettingsServiceProtocol,
         collectOrderPaymentAnalyticsTracker: POSCollectOrderPaymentAnalyticsTracking,
         searchHistoryService: POSSearchHistoryProviding,
         barcodeScanService: PointOfSaleBarcodeScanServiceProtocol,
         posEligibilityChecker: POSEntryPointEligibilityCheckerProtocol,
         siteTimezone: TimeZone = .current,
         defaultSiteName: String?,
         siteSettings: [SiteSetting],
         grdbManager: GRDBManagerProtocol?,
         catalogSyncCoordinator: POSCatalogSyncCoordinatorProtocol?,
         isLocalCatalogEligible: Bool,
         receiptSettingsAdminURL: String,
         tapToPayAvailabilityChecker: POSTapToPayAvailabilityChecking? = nil,
         preferredConnectionMethod: CardReaderConnectionMethod = .bluetooth,
         receiptPrinter: ReceiptPrinterServiceProtocol? = nil,
         services: POSDependencyProviding,
         httpsConfigurationNotice: POSHTTPSConfigurationNotice? = nil,
         itemProvider: PointOfSaleItemServiceProtocol? = nil,
         registerOnDismiss: @escaping (@escaping () -> Void) -> Bool = { _ in true }) {
        self.registerOnDismiss = registerOnDismiss
        self.onPointOfSaleModeActiveStateChange = onPointOfSaleModeActiveStateChange

        let selectedItemProvider = itemProvider ?? PointOfSaleItemService(currencySettings: services.currency.currencySettings)

        // Use observable controller with GRDB if local catalog is eligible,
        // otherwise fall back to standard controller.
        let catalogSyncStrategy = POSCheckoutCatalogStrategy(isLocalCatalogEligible: isLocalCatalogEligible,
                                                            hasDatabase: grdbManager != nil,
                                                            hasSyncCoordinator: catalogSyncCoordinator != nil)
        if catalogSyncStrategy == .localCatalog, let grdbManager, let catalogSyncCoordinator {
            self.itemsController = PointOfSaleObservableItemsController(
                siteID: siteID,
                grdbManager: grdbManager,
                currencySettings: services.currency.currencySettings,
                catalogSyncCoordinator: catalogSyncCoordinator
            )
        } else {
            self.itemsController = PointOfSaleItemsController(
                itemProvider: selectedItemProvider,
                itemFetchStrategyFactory: itemFetchStrategyFactory,
                analyticsProvider: services.analytics
            )
        }
        self.purchasableItemsSearchController = PointOfSaleItemsController(
            itemProvider: selectedItemProvider,
            itemFetchStrategyFactory: itemFetchStrategyFactory,
            initialState: .init(containerState: .content,
                                itemsStack: .init(root: .loaded([], hasMoreItems: true), itemStates: [:])),
            analyticsProvider: services.analytics
        )
        self.couponsController = PointOfSaleCouponsController(itemProvider: couponProvider,
                                                              fetchStrategyFactory: couponFetchStrategyFactory,
                                                              analyticsProvider: services.analytics)
        self.couponsSearchController = PointOfSaleCouponsController(itemProvider: couponProvider,
                                                                    fetchStrategyFactory: couponFetchStrategyFactory,
                                                                    analyticsProvider: services.analytics)
        self.cardPresentPaymentService = cardPresentPaymentService
        self.refundSubmissionProcessor = refundSubmissionProcessor
        let receiptSender = POSReceiptSender(siteID: siteID,
                                             orderService: orderService,
                                             receiptService: receiptService,
                                             analytics: services.analytics,
                                             pluginsService: pluginsService)
        self.orderController = PointOfSaleOrderController(orderService: orderService,
                                                          receiptSender: receiptSender,
                                                          currencySettingsProvider: services.currency,
                                                          analytics: services.analytics)
        let printerConnectionController = receiptPrinter.map { POSPrinterConnectionController(service: $0, analytics: services.analytics) }
        self.settingsController = PointOfSaleSettingsController(siteID: siteID,
                                                                settingsService: settingsService,
                                                                cardPresentPaymentService: cardPresentPaymentService,
                                                                pluginsService: pluginsService,
                                                                defaultSiteName: defaultSiteName,
                                                                siteSettings: siteSettings,
                                                                grdbManager: grdbManager,
                                                                catalogSyncCoordinator: catalogSyncCoordinator,
                                                                isLocalCatalogEligible: isLocalCatalogEligible,
                                                                receiptSettingsAdminURL: receiptSettingsAdminURL,
                                                                analytics: services.analytics,
                                                                printerConnectionController: printerConnectionController)
        self.collectOrderPaymentAnalyticsTracker = collectOrderPaymentAnalyticsTracker
        self.searchHistoryService = searchHistoryService
        self.popularPurchasableItemsController = PointOfSaleItemsController(
            itemProvider: selectedItemProvider,
            itemFetchStrategyFactory: popularItemFetchStrategyFactory,
            analyticsProvider: services.analytics
        )
        self.barcodeScanService = barcodeScanService
        self.receiptSender = receiptSender
        self.posEntryPointController = POSEntryPointController(eligibilityChecker: posEligibilityChecker)
        let ordersController = POSOrderListController(orderListFetchStrategyFactory: orderListFetchStrategyFactory,
                                                      refundsService: refundsService)
        self.orderListModel = POSOrderListModel(ordersController: ordersController,
                                                refundController: POSRefundController(refundSubmissionProcessor: refundSubmissionProcessor),
                                                receiptSender: receiptSender,
                                                refundSubmissionModel: refundSubmissionProcessor.stateModel)
        if isLocalCatalogEligible, let grdbManager {
            self.cartProductObserver = POSCartProductObserver(
                siteID: siteID,
                grdbManager: grdbManager,
                currencySettings: services.currency.currencySettings
            )
        } else {
            self.cartProductObserver = nil
        }
        if services.featureFlags.isFeatureFlagEnabled(.pointOfSaleParkedCarts), isLocalCatalogEligible, let grdbManager {
            self.parkedCartsController = POSParkedCartsController(
                orderService: orderService,
                itemResolver: POSCatalogItemResolver(siteID: siteID,
                                                     grdbManager: grdbManager,
                                                     currencySettings: services.currency.currencySettings),
                couponService: couponProvider,
                couponFetchStrategyFactory: couponFetchStrategyFactory,
                currencySettingsProvider: services.currency)
        } else {
            self.parkedCartsController = nil
        }
        self.siteTimezone = siteTimezone
        self.services = services
        self.siteID = siteID
        self.catalogSyncCoordinator = catalogSyncCoordinator
        self.isLocalCatalogEligible = isLocalCatalogEligible
        self.tapToPayAvailabilityChecker = tapToPayAvailabilityChecker
        self.preferredConnectionMethod = preferredConnectionMethod
        self.receiptPrinter = receiptPrinter
        self.httpsConfigurationNotice = httpsConfigurationNotice
        self._onboardingGuideModel = State(initialValue: POSOnboardingGuideModel(
            siteID: siteID,
            featureFlags: services.featureFlags,
            analytics: services.analytics
        ))
    }

    private var isCompactLayout: Bool {
        layoutScale == .compact
    }

    public var body: some View {
        Group {
            if let posModel, let lockSettings {
                PointOfSaleDashboardView(httpsConfigurationNotice: httpsConfigurationNotice,
                                         opensAfterOnboardingGuide: onboardingGuideModel.wasShown,
                                         // After the guide, time loading from Start selling rather than from POS open.
                                         posOpenedLoadTracker: onboardingGuideModel.wasShown ? nil : posOpenedLoadTracker,
                                         onLoaded: onboardingGuideModel.posLoaded)
                    .environment(posModel)
                    .environment(posModel.paymentModel)
                    .posAutoLockActivityTracking(
                        session: accessSession,
                        paymentModel: posModel.paymentModel,
                        aggregateModel: posModel,
                        orderListModel: orderListModel,
                        settings: lockSettings
                    )
            } else {
                PointOfSaleLoadingView()
            }
        }
        .overlay {
            if onboardingGuideModel.visibility == .visible {
                POSOnboardingGuideView(model: onboardingGuideModel, onExit: requestExit)
                    // VoiceOver stays in the guide while it covers POS.
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
            }
        }
        .onChange(of: posEntryPointController.eligibilityState, initial: true) { _, eligibilityState in
            onboardingGuideModel.resolveVisibility(eligibilityState: eligibilityState)
        }
        // POS waits behind the guide, so its catalog sync starts only once the guide is gone.
        .task(id: onboardingGuideModel.visibility) {
            guard onboardingGuideModel.visibility == .hidden else { return }
            // We create the posModel in a task, not init, to avoid creating multiple copies during the view's lifecycle.
            // Confusingly, init can be called more than once, but `task` matches the lifecycle.
            // See https://developer.apple.com/documentation/swiftui/state#Store-observable-objects for details.
            // Check for nil because returning from the full-screen Tap to Pay payment simulation can restart this task.
            guard posModel == nil, let lockSettings else { return }
            let session = accessSession
            if services.featureFlags.isFeatureFlagEnabled(.pointOfSaleRoles) {
                settingsController.configureSecurity(store: POSLocalPINStore(siteID: siteID), session: session, lockSettings: lockSettings)
            }
            posModel = PointOfSaleAggregateModel(
                entryPointController: posEntryPointController,
                itemsController: itemsController,
                purchasableItemsSearchController: purchasableItemsSearchController,
                couponsController: couponsController,
                couponsSearchController: couponsSearchController,
                cardPresentPaymentService: cardPresentPaymentService,
                orderController: orderController,
                settingsController: settingsController,
                analytics: services.analytics,
                collectOrderPaymentAnalyticsTracker: collectOrderPaymentAnalyticsTracker,
                searchHistoryService: searchHistoryService,
                popularPurchasableItemsController: popularPurchasableItemsController,
                barcodeScanService: barcodeScanService,
                receiptSender: receiptSender,
                siteID: siteID,
                catalogSyncCoordinator: catalogSyncCoordinator,
                cartProductObserver: cartProductObserver,
                isLocalCatalogEligible: isLocalCatalogEligible,
                tapToPayAvailabilityController: tapToPayAvailabilityChecker.map { checker in
                    POSTapToPayAvailabilityController(availabilityChecker: checker,
                                                      analytics: services.analytics)
                },
                receiptPrinter: receiptPrinter,
                preferredConnectionMethod: preferredConnectionMethod,
                cardPaymentSelectionMode: isCompactLayout ? .compact : .large,
                isPOSLocked: { session.isLocked },
                isCardPaymentEnabled: { [featureFlags = services.featureFlags, preferences = settingsController.paymentMethodPreferences] in
                    !featureFlags.isFeatureFlagEnabled(.pointOfSaleOtherPaymentMethods) || preferences.preferences.isCardEnabled
                },
                parkedCartsController: parkedCartsController)

            let cleanup = { [posModel, posModalManager, onPointOfSaleModeActiveStateChange] in
                onPointOfSaleModeActiveStateChange(false)
                posModalManager.onDisappear()
                posModel?.pointOfSaleClosed()
            }
            guard registerOnDismiss(cleanup) else {
                cleanup()
                return
            }
            onPointOfSaleModeActiveStateChange(true)

            // Warm the store's receipt settings while POS starts up so printing a receipt after a
            // payment doesn't wait on a fetch.
            await posModel?.preloadReceiptStoreInformation()
        }
        .environment(\.posAnalytics, services.analytics)
        .environment(\.posCurrencyProvider, services.currency)
        .environment(\.posFeatureFlags, services.featureFlags)
        .environment(\.posConnectivityProvider, services.connectivity)
        .environment(\.posExternalNavigation, services.externalNavigation)
        .environment(\.posExternalViews, services.externalViews)
        .environmentObject(posModalManager)
        .environmentObject(posSheetManager)
        .environmentObject(posCoverManager)
        .environment(orderListModel)
        .environment(orderListModel.refundSubmissionModel)
        .environment(\.siteTimezone, siteTimezone)
        .injectKeyboardObserver()
        .onChange(of: isCompactLayout) { _, isCompactLayout in
            posModel?.paymentModel.updateCardPaymentSelectionMode(isCompactLayout ? .compact : .large)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            Task { @MainActor in
                posModel?.paymentModel.cancelCardPaymentForLock()
                if accessSession.isLocked || (accessSession.isPINProtectionEnabled && lockSettings?.preferences.locksInBackground == true) {
                    interruptRefundForLock()
                }
            }
        }
        .onChange(of: accessSession.isLocked) { _, isLocked in
            if isLocked {
                interruptRefundForLock()
                return
            }
            guard let paymentModel = posModel?.paymentModel else { return }
            Task { await paymentModel.restartCardPaymentAfterUnlock() }
        }
    }

    private func interruptRefundForLock() {
        if orderListModel.interruptRefundForLock() {
            refundSubmissionProcessor.interruptCardPresentRefundForLock()
        }
    }
}

#if DEBUG
#Preview {
    PointOfSaleEntryPointView(
        siteID: 1,
        itemFetchStrategyFactory: PointOfSaleItemFetchStrategyFactoryPreview(),
        popularItemFetchStrategyFactory: PointOfSaleItemFetchStrategyFactoryPreview(),
        couponProvider: PointOfSaleCouponServicePreview(),
        couponFetchStrategyFactory: PointOfSaleCouponFetchStrategyFactoryPreview(),
        orderListFetchStrategyFactory: POSOrderListFetchStrategyFactoryPreview(),
        orderService: POSOrderServicePreview(),
        refundsService: POSRefundsServicePreview(),
        refundSubmissionProcessor: POSNoOpRefundSubmissionProcessor(),
        onPointOfSaleModeActiveStateChange: { _ in },
        cardPresentPaymentService: CardPresentPaymentPreviewService(),
        receiptService: POSReceiptServicePreview(),
        pluginsService: PluginsServicePreview(),
        settingsService: PointOfSaleSettingsServicePreview(),
        collectOrderPaymentAnalyticsTracker: POSCollectOrderPaymentPreviewAnalytics(),
        searchHistoryService: PointOfSalePreviewHistoryService(),
        barcodeScanService: PointOfSalePreviewBarcodeScanService(),
        posEligibilityChecker: PointOfSalePreviewTabEligibilityChecker(),
        defaultSiteName: "Demo Store",
        siteSettings: [],
        grdbManager: nil,
        catalogSyncCoordinator: nil,
        isLocalCatalogEligible: false,
        receiptSettingsAdminURL: "",
        services: POSPreviewServices()
    )
    .environment(\.posLaunchLockSettings, POSLockSettings(siteID: 1))
}

#endif
