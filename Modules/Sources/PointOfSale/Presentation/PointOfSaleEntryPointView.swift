import SwiftUI
import UIKit
import protocol Storage.GRDBManagerProtocol
import protocol Yosemite.POSCatalogSyncCoordinatorProtocol
import protocol Yosemite.POSCartProductObserving
import class Yosemite.POSCartProductObserver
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
    @State private var accessSession: POSAccessSession = UnrestrictedPOSAccessSession()
    @State private var lockSettings: POSLockSettings
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss
    @State private var onboardingGuideModel: POSOnboardingGuideModel
    @State private var isOnboardingGuideFadingOut = false
    @State private var onboardingGuideOpacity: Double = 1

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
        self._lockSettings = State(initialValue: POSLockSettings(siteID: siteID))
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

    public var body: some View {
        GeometryReader { geometry in
            // Keep native compact windows compact; collapse regular windows that cannot fit two panes.
            let isCompactLayout = horizontalSizeClass == .compact || geometry.size.width < Constants.minimumSplitWidth
            content(isCompactLayout: isCompactLayout)
                .environment(\.posHeaderTopPadding, geometry.safeAreaInsets.top > Constants.maximumTopClearance ? 0 : nil)
                .environment(\.horizontalSizeClass, isCompactLayout ? .compact : .regular)
        }
    }

    private func content(isCompactLayout: Bool) -> some View {
        // A ZStack, not a Group: a Group applies its modifiers to the current branch, so the onboarding guide overlay
        // would be rebuilt when POS replaces the loading view, cutting its fade-out short.
        ZStack {
            if let posModel {
                PointOfSaleDashboardView(httpsConfigurationNotice: httpsConfigurationNotice,
                                         opensAfterOnboardingGuide: onboardingGuideModel.wasShown)
                    .environment(posModel)
                    .environment(posModel.paymentModel)
                    // Lock modifiers capture their session once; keep this branch gated on the model created after accessSession is set.
                    .posAutoLockActivityTracking(
                        session: accessSession,
                        paymentModel: posModel.paymentModel,
                        aggregateModel: posModel,
                        settings: lockSettings
                    )
                    .posLockScreenOverlay()
            } else {
                PointOfSaleLoadingView()
            }
        }
        .overlay {
            if onboardingGuideModel.visibility == .visible || isOnboardingGuideFadingOut {
                POSOnboardingGuideView(model: onboardingGuideModel,
                                       onStartSelling: fadeOutOnboardingGuide,
                                       onExit: { dismiss() })
                    // VoiceOver stays in the guide while it covers POS.
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .allowsHitTesting(!isOnboardingGuideFadingOut)
                    .opacity(onboardingGuideOpacity)
                    // Catches taps until the guide is gone, so the second tap of a double tap on Start selling
                    // neither repeats it nor reaches POS while it is still hidden, such as Exit POS while the catalog syncs.
                    // Kept outside the opacity, so it catches taps for the whole fade. It needs a gesture to stop taps.
                    .overlay {
                        if isOnboardingGuideFadingOut {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture {}
                                .ignoresSafeArea()
                                .accessibilityHidden(true)
                        }
                    }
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
            guard posModel == nil else { return }
            // Session initialization persists lock state, so it must run once, before content is exposed.
            let session: POSAccessSession
            do {
                session = try await POSAccessSessionFactory.make(siteID: siteID, featureFlags: services.featureFlags,
                                                                 shouldCreate: { posModel == nil })
            } catch {
                return
            }
            guard !Task.isCancelled, posModel == nil else {
                session.endSession()
                return
            }
            accessSession = session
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
                isPOSLocked: { session.isLocked })

            let cleanup = { [posModel, posModalManager, session, onPointOfSaleModeActiveStateChange] in
                session.endSession()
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
        .environment(\.posPINRecovery, services.pinRecovery)
        .environmentObject(posModalManager)
        .environmentObject(posSheetManager)
        .environmentObject(posCoverManager)
        .environment(orderListModel)
        .environment(orderListModel.refundSubmissionModel)
        .environment(\.siteTimezone, siteTimezone)
        .injectKeyboardObserver()
        .environment(\.posLayoutScale, isCompactLayout ? .compact : .regular)
        .environment(\.posAccessSession, accessSession)
        .onChange(of: isCompactLayout) { _, isCompactLayout in
            posModel?.paymentModel.updateCardPaymentSelectionMode(isCompactLayout ? .compact : .large)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            // Active app switch, not idle - lock even mid-payment.
            guard lockSettings.preferences.locksInBackground,
                  accessSession.isPINProtectionEnabled, accessSession.currentStaff != nil else { return }
            accessSession.lock()
            posModel?.paymentModel.cancelCardPaymentForLock()
        }
        .onChange(of: accessSession.isLocked) { _, isLocked in
            guard !isLocked, let paymentModel = posModel?.paymentModel else { return }
            Task { await paymentModel.restartCardPaymentAfterUnlock() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            let session = accessSession
            Task { await session.saveElapsedTime() }
        }
    }

    private func fadeOutOnboardingGuide() {
        guard !isOnboardingGuideFadingOut else {
            return
        }
        isOnboardingGuideFadingOut = true
        withAnimation(.easeOut(duration: Constants.onboardingGuideFadeOutDuration)) {
            onboardingGuideOpacity = 0
        } completion: {
            isOnboardingGuideFadingOut = false
        }
    }

    private enum Constants {
        static let minimumSplitWidth: CGFloat = 700
        // Preserve usual phone and tablet padding; a taller system bar supplies the top clearance.
        static let maximumTopClearance: CGFloat = 64
        // Longer than the gap between the two taps of a double tap.
        static let onboardingGuideFadeOutDuration: TimeInterval = 0.3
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
}

#endif
