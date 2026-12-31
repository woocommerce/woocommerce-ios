import CocoaLumberjackSwift
import Foundation
import Combine
import Observation

import protocol Yosemite.POSOrderableItem
import protocol WooFoundation.Analytics
import struct WooFoundation.WooAnalyticsEvent
import struct Yosemite.Order
import struct Yosemite.ReceiptStoreInformation
import struct Yosemite.ReceiptCashDetails
import struct Yosemite.OrderItem
import struct Yosemite.POSCoupon
import enum Hardware.HIDBarcodeParserError
import struct Yosemite.POSCustomAmount
import struct Yosemite.POSParkedCart
import enum Yosemite.POSItem
import enum Yosemite.SystemStatusAction
import protocol Yosemite.POSSearchHistoryProviding
import enum Yosemite.POSItemType
import protocol Yosemite.PointOfSaleBarcodeScanServiceProtocol
import enum Yosemite.PointOfSaleBarcodeScanError
import protocol Yosemite.POSCatalogSyncCoordinatorProtocol
import protocol Yosemite.POSCartProductObserving
import class Yosemite.POSCatalogSyncCoordinator
import enum Yosemite.POSCatalogSyncState
import enum Yosemite.CardReaderSoftwareUpdateState
import struct Yosemite.POSSimpleProduct
import struct Yosemite.POSVariation
import protocol Yosemite.ReceiptPrinterServiceProtocol

@MainActor
protocol PointOfSaleAggregateModelProtocol {
    var cart: Cart { get }
    func addToCart(_ item: POSItem)
    func remove(cartItem: CartItem)

    func saveSearchTerm(_ term: String, for itemType: POSItemType)
}

@MainActor
@Observable final class PointOfSaleAggregateModel: PointOfSaleAggregateModelProtocol {
    private(set) var orderStage: PointOfSaleOrderStage = .building
    private var checkoutGeneration = 0

    let paymentModel: POSPaymentModel

    // Temporary forwarding properties for backward compatibility while views are migrated
    // to read directly from paymentModel via the environment. Remove once migration is complete.
    var cardReaderConnectionStatus: CardPresentPaymentReaderConnectionStatus { paymentModel.cardReaderConnectionStatus }
    var paymentState: PointOfSalePaymentState { paymentModel.paymentState }
    var cardPresentPaymentAlertViewModel: PointOfSaleCardPresentPaymentAlertType? {
        get { paymentModel.cardPresentPaymentAlertViewModel }
        set { paymentModel.cardPresentPaymentAlertViewModel = newValue }
    }
    var cardPresentPaymentInlineMessage: PointOfSaleCardPresentPaymentMessageType? { paymentModel.cardPresentPaymentInlineMessage }
    var cardPresentPaymentOnboardingViewContainer: CardPresentPaymentOnboardingViewContainer? {
        get { paymentModel.cardPresentPaymentOnboardingViewContainer }
        set { paymentModel.cardPresentPaymentOnboardingViewContainer = newValue }
    }

    var isCardReaderUpdateAvailable: Bool { paymentModel.isCardReaderUpdateAvailable }

    /// Whether a receipt printer is currently connected. `false` when the printer feature is off
    /// (no connection controller) or no printer is paired.
    var isReceiptPrinterConnected: Bool {
        settingsController.printerConnectionController?.isConnected ?? false
    }

    private(set) var cart: Cart = .init() {
        didSet { rebuildCartProductObservation() }
    }

    /// Presents the full-screen custom amount flow over both panes; assigning `nil` dismisses it.
    /// Lives on the model because add starts in the products pane and edit starts in the cart.
    var customAmountFlow: POSCustomAmountFlow?

    /// Coupon codes a resumed parked cart could not apply. The cart shows them in a notice until dismissed.
    private(set) var unavailableResumedCouponCodes: [String] = []

    /// A problem with a resume that the cart found after the list closed. The cart shows it until dismissed.
    private(set) var resumedCartNotice: POSResumedCartNotice?

    /// True while the current cart is saved before a resumed cart replaces it.
    private(set) var isSavingCartBeforeResume = false

    var orderState: PointOfSaleOrderState { orderController.orderState.externalState }
    var orderID: Int64? { orderController.orderState.order?.orderID }

    let entryPointController: POSEntryPointController
    let purchasableItemsController: PointOfSaleItemsControllerProtocol
    let purchasableItemsSearchController: PointOfSaleSearchingItemsControllerProtocol
    let popularPurchasableItemsController: PointOfSaleItemsControllerProtocol
    let couponsController: PointOfSaleCouponsControllerProtocol
    let couponsSearchController: PointOfSaleSearchingItemsControllerProtocol
    let settingsController: POSSettingsControllerProtocol

    private let cardPresentPaymentService: CardPresentPaymentFacade
    private let orderController: PointOfSaleOrderControllerProtocol
    private let analytics: POSAnalyticsProviding
    private let collectOrderPaymentAnalyticsTracker: POSCollectOrderPaymentAnalyticsTracking
    let searchHistoryService: POSSearchHistoryProviding
    private let barcodeScanService: PointOfSaleBarcodeScanServiceProtocol
    private let siteID: Int64
    private let customAmountTaxPreferences: POSCustomAmountTaxPreferenceStoring
    private let catalogSyncCoordinator: POSCatalogSyncCoordinatorProtocol?

    private let soundPlayer: PointOfSaleSoundPlayerProtocol
    private let cartProductObserver: POSCartProductObserving?

    /// nil when parking is unavailable (feature flag off or local catalog not in use).
    let parkedCartsController: POSParkedCartsControllerProtocol?

    /// Indicates whether the local catalog feature is enabled for this store
    let isLocalCatalogEligible: Bool

    /// Resolves whether Tap to Pay is available for the current device + site. Optional
    /// so existing callers (previews, tests) keep working — when nil the rest of POS
    /// behaves as if TTP is not available.
    private(set) var tapToPayAvailabilityController: POSTapToPayAvailabilityController?

    /// Receipt-printer backend for POS. Optional so existing callers (previews, tests)
    /// keep working — when nil POS behaves as if receipt printing is not available.
    private(set) var receiptPrinter: ReceiptPrinterServiceProtocol?

    private var cancellables: Set<AnyCancellable> = []
    // Private storage of the concrete coordinator
    private let _viewStateCoordinator = PointOfSaleViewStateCoordinator()

    // Interface that only exposes reset functionality, for use in the aggregate model
    private var viewStateCoordinator: PointOfSaleViewStateResettable {
        _viewStateCoordinator
    }

    // Type-safe accessor specifically for the view
    var viewStateCoordinatorForView: PointOfSaleViewStateCoordinator {
        _viewStateCoordinator
    }

    var defaultCustomAmountIsTaxable: Bool {
        customAmountTaxPreferences.isTaxable(for: siteID)
    }

    // Track stale sync warning (only relevant when using local catalog)
    var isStaleSyncWarningDismissed: Bool = false
    private var hasTrackedStaleSyncWarningShown = false
    private var lastKnownFullSyncDate: Date?

    var showStaleSyncWarning: Bool {
        // Only show warning if using local catalog
        guard isLocalCatalogEligible else {
            return false
        }

        guard let syncDate = currentFullSyncState?.lastFullSyncDate ?? lastKnownFullSyncDate,
              let thresholdDate = Calendar.current.date(byAdding: .day, value: -Constants.staleSyncThresholdDays, to: Date()) else {
            return false
        }

        return syncDate < thresholdDate && !isStaleSyncWarningDismissed
    }

    init(entryPointController: POSEntryPointController,
         itemsController: PointOfSaleItemsControllerProtocol,
         purchasableItemsSearchController: PointOfSaleSearchingItemsControllerProtocol,
         couponsController: PointOfSaleCouponsControllerProtocol,
         couponsSearchController: PointOfSaleSearchingItemsControllerProtocol,
         cardPresentPaymentService: CardPresentPaymentFacade,
         orderController: PointOfSaleOrderControllerProtocol,
         settingsController: POSSettingsControllerProtocol,
         analytics: POSAnalyticsProviding,
         collectOrderPaymentAnalyticsTracker: POSCollectOrderPaymentAnalyticsTracking,
         searchHistoryService: POSSearchHistoryProviding,
         popularPurchasableItemsController: PointOfSaleItemsControllerProtocol,
         barcodeScanService: PointOfSaleBarcodeScanServiceProtocol,
         receiptSender: POSReceiptSending,
         soundPlayer: PointOfSaleSoundPlayerProtocol = PointOfSaleSoundPlayer(),
         paymentState: PointOfSalePaymentState = .idle,
         siteID: Int64,
         catalogSyncCoordinator: POSCatalogSyncCoordinatorProtocol? = nil,
         cartProductObserver: POSCartProductObserving? = nil,
         isLocalCatalogEligible: Bool = false,
         tapToPayAvailabilityController: POSTapToPayAvailabilityController? = nil,
         receiptPrinter: ReceiptPrinterServiceProtocol? = nil,
         preferredConnectionMethod: CardReaderConnectionMethod = .bluetooth,
         cardPaymentSelectionMode: POSCardPaymentSelectionMode = .large,
         customAmountTaxPreferences: POSCustomAmountTaxPreferenceStoring = POSCustomAmountTaxPreferences(),
         isPOSLocked: @escaping @MainActor () -> Bool = { false },
         isCardPaymentEnabled: @escaping @MainActor () -> Bool = { true },
         parkedCartsController: POSParkedCartsControllerProtocol? = nil) {
        self.entryPointController = entryPointController
        self.purchasableItemsController = itemsController
        self.purchasableItemsSearchController = purchasableItemsSearchController
        self.couponsController = couponsController
        self.couponsSearchController = couponsSearchController
        self.cardPresentPaymentService = cardPresentPaymentService
        self.orderController = orderController
        self.settingsController = settingsController
        self.analytics = analytics
        self.collectOrderPaymentAnalyticsTracker = collectOrderPaymentAnalyticsTracker
        self.searchHistoryService = searchHistoryService
        self.popularPurchasableItemsController = popularPurchasableItemsController
        self.barcodeScanService = barcodeScanService
        self.soundPlayer = soundPlayer
        self.siteID = siteID
        self.customAmountTaxPreferences = customAmountTaxPreferences
        self.catalogSyncCoordinator = catalogSyncCoordinator
        self.cartProductObserver = cartProductObserver
        self.parkedCartsController = parkedCartsController
        self.isLocalCatalogEligible = isLocalCatalogEligible
        self.tapToPayAvailabilityController = tapToPayAvailabilityController
        self.receiptPrinter = receiptPrinter

        // Payment controller is created with cart-specific dependencies.
        // The weak self captures below are safe because paymentModel is owned by self.
        weak var weakSelf: PointOfSaleAggregateModel?
        self.paymentModel = POSPaymentModel(
            cardPresentPaymentService: cardPresentPaymentService,
            orderProvider: POSCartPaymentOrderProvider(orderController: orderController),
            cashPaymentHandler: POSCartCashPaymentHandler(orderController: orderController),
            scanToPayHandler: POSCartScanToPayHandler(orderController: orderController),
            scanToPayVerifier: POSCartScanToPayVerifier(orderController: orderController),
            markAsPaidHandler: POSCartMarkAsPaidHandler(orderController: orderController),
            freeOrderHandler: { try await orderController.completeFreeOrder() },
            receiptSender: receiptSender,
            receiptPrinter: receiptPrinter,
            configuration: .cart(
                onNewOrder: { weakSelf?.startNewCart() },
                onEditOrder: { weakSelf?.addMoreToCart() },
                onSuccessScreenBarcodeScanned: { barcode in
                    weakSelf?.startNewCart()
                    weakSelf?.barcodeScanned(barcode)
                }),
            analytics: analytics,
            collectOrderPaymentAnalyticsTracker: collectOrderPaymentAnalyticsTracker,
            preferredConnectionMethod: preferredConnectionMethod,
            cardPaymentSelectionMode: cardPaymentSelectionMode,
            paymentState: paymentState,
            isPOSLocked: isPOSLocked,
            isCardPaymentEnabled: isCardPaymentEnabled)
        weakSelf = self

        setupReaderReconnectionObservation()
        observeCardPaymentAvailability(isCardPaymentEnabled)
        setupPaymentSuccessObservation()
        subscribeToCartProductUpdates()
        performInitialSyncIfNeeded()
    }
}

// MARK: - Cart
extension PointOfSaleAggregateModel {
    func addToCart(_ item: POSItem) {
        trackCustomerInteractionStarted()
        cart.add(item)
    }

    func remove(cartItem: CartItem) {
        switch cartItem.type {
        case .purchasableItem:
            cart.purchasableItems.removeAll { $0.id == cartItem.id }
        case .coupon:
            cart.coupons.removeAll { $0.id == cartItem.id }
        case .customAmount:
            cart.removeCustomAmount(id: cartItem.id)
        }
    }

    func cancelLoadingItem(id: UUID) {
        cart.removeItem(id: id)
    }

    func removeAllItemsFromCart(types: [CartItemType] =  CartItemType.allCases) {
        for type in types {
            switch type {
            case .purchasableItem:
                // Queued scans must not repopulate the cleared cart.
                checkoutGeneration += 1
                cart.purchasableItems.removeAll()
            case .coupon:
                cart.coupons.removeAll()
            case .customAmount:
                cart.customAmounts.removeAll()
            }
        }
    }

    func startAddingCustomAmount() {
        guard customAmountFlow == nil else { return }
        analytics.track(.pointOfSaleCustomAmountEntryRowTapped)
        customAmountFlow = .add
    }

    func upsertCustomAmount(_ customAmount: POSCustomAmount, mode: WooAnalyticsEvent.PointOfSale.CustomAmountMode) {
        analytics.track(event: .PointOfSale.customAmountSubmitted(mode: mode, isTaxable: customAmount.isTaxable))
        trackCustomerInteractionStarted()
        cart.upsertCustomAmount(customAmount)
        customAmountTaxPreferences.setTaxable(customAmount.isTaxable, for: siteID)
    }

    func removeCustomAmount(id: UUID) {
        cart.removeCustomAmount(id: id)
    }

    func addMoreToCart() {
        setStateForEditing()
    }

    func leaveCheckout() {
        // A paid order can't be edited or charged again, so leaving its success screen starts a fresh cart.
        guard !paymentState.isSuccess else {
            startNewCart()
            return
        }
        setStateForEditing()
    }

    func startNewCart() {
        unavailableResumedCouponCodes = []
        resumedCartNotice = nil
        collectOrderPaymentAnalyticsTracker.resetCheckoutTiming()
        removeAllItemsFromCart()
        orderController.clearOrder()
        setStateForEditing()
        viewStateCoordinator.reset()
    }

    private func setStateForEditing() {
        checkoutGeneration += 1
        orderStage = .building
        paymentModel.reset()
    }

    /// Removes missing products from the cart only (catalog is auto-cleaned when errors are detected)
    /// - Parameters:
    ///   - productIDs: Product IDs to remove (for simple products)
    ///   - variationIDs: Variation IDs to remove (for variations)
    func removeMissingProductsFromCart(productIDs: Set<Int64>, variationIDs: Set<Int64>) {
        cart.purchasableItems.removeAll { item in
            guard case .loaded(let orderableItem) = item.state else { return false }

            // Check if it's a simple product matching the product IDs
            if let simpleProduct = orderableItem as? POSSimpleProduct {
                return productIDs.contains(simpleProduct.productID)
            }
            // Check if it's a variation matching the variation IDs
            else if let variation = orderableItem as? POSVariation {
                return variationIDs.contains(variation.productVariationID)
            }
            return false
        }
    }

    /// Removes identified missing products from the catalog only (not from cart)
    /// - Parameter missingProducts: Array of missing product info
    private func removeIdentifiedMissingProductsFromCatalog(_ missingProducts: [PointOfSaleOrderState.OrderStateError.MissingProductInfo]) async {
        let (productIDs, variationIDs) = missingProducts.extractProductAndVariationIDs()

        // Remove from local catalog only if we have identifiable products
        guard !productIDs.isEmpty || !variationIDs.isEmpty else { return }

        if let catalogSyncCoordinator {
            do {
                try await catalogSyncCoordinator.deleteProductsFromCatalog(
                    Array(productIDs),
                    variationIDs: Array(variationIDs),
                    siteID: siteID
                )
                DDLogInfo("🗑️ Auto-removed \(productIDs.count) products and \(variationIDs.count) variations from local catalog (unavailable items)")
            } catch {
                DDLogError("⚠️ Failed to auto-remove unavailable products from local catalog: \(error)")
            }
        }
    }
}

// MARK: - Parked carts
extension PointOfSaleAggregateModel {
    var isParkingAvailable: Bool {
        parkedCartsController != nil
    }

    var canParkCart: Bool {
        isParkingAvailable && orderStage == .building && cart.hasLoadedItems
    }

    func parkCart(name: String?) async throws(POSParkedCartsError) {
        guard let parkedCartsController, canParkCart else {
            throw .parkFailed
        }
        try await parkedCartsController.park(cart: cart, name: name, heldOrder: orderController.orderState.order)
        startNewCart()
        analytics.track(.pointOfSaleCartParked)
    }

    /// Checks that `parkedCart` can be resumed, from local data only, and throws if not. The returned task then replaces the cart.
    /// With `savingCurrentCart`, the task saves the current cart first, so a failed resume leaves it saved rather than lost.
    /// After the cart shows, the task deletes the saved order; a failure there leaves the cart and sets `resumedCartNotice`.
    @discardableResult
    func resumeParkedCart(_ parkedCart: POSParkedCart, savingCurrentCart: Bool = false) async throws(POSParkedCartsError) -> Task<Void, Never> {
        // Resuming over a cart that is being paid for would orphan its order.
        guard let parkedCartsController, orderStage == .building else {
            throw .resumeFailed
        }
        let resumed = try await parkedCartsController.prepareResume(parkedCart)
        resumedCartNotice = nil
        return Task { [weak self] in
            await self?.finishResume(parkedCart, resumed: resumed, savingCurrentCart: savingCurrentCart, controller: parkedCartsController)
        }
    }

    func dismissResumedCartNotice() {
        resumedCartNotice = nil
    }

    func dismissUnavailableResumedCouponsNotice() {
        unavailableResumedCouponCodes = []
    }
}

private extension PointOfSaleAggregateModel {
    func finishResume(_ parkedCart: POSParkedCart,
                      resumed: POSResumedCart,
                      savingCurrentCart: Bool,
                      controller: POSParkedCartsControllerProtocol) async {
        if savingCurrentCart {
            isSavingCartBeforeResume = true
            defer { isSavingCartBeforeResume = false }
            do {
                try await parkCart(name: nil)
            } catch {
                resumedCartNotice = .saveCurrentCartFailed
                return
            }
        }

        startNewCart()
        cart = resumed.cart
        unavailableResumedCouponCodes = resumed.missingCouponCodes
        analytics.track(.pointOfSaleParkedCartResumed)

        do {
            try await controller.finishResume(parkedCart)
        } catch {
            resumedCartNotice = error == .alreadyResumed ? .alreadyGone : .notRemoved
        }
    }
}

enum POSResumedCartNotice: Equatable {
    /// The current cart could not be saved, so the saved cart was not resumed.
    case saveCurrentCartFailed
    /// The store no longer has the saved cart: it was resumed or deleted elsewhere.
    /// The store's answer is the same in both cases, so the cart can't say which.
    case alreadyGone
    /// The saved cart is still in the list, so it could be resumed again.
    case notRemoved
}

// MARK: - Barcode Scanning
extension PointOfSaleAggregateModel {
    @discardableResult
    func barcodeScanned(_ result: Result<String, HIDBarcodeParserError>) -> Task<Void, Never> {
        let currentCheckoutGeneration = checkoutGeneration
        return Task { [weak self] in
            // A queued result must still belong to this cart, even after returning to building.
            guard let self,
                  self.orderStage == .building,
                  self.checkoutGeneration == currentCheckoutGeneration else { return }
            switch result {
            case .success(let barcode):
                await handleSuccessfulScan(barcode: barcode)
            case .failure(let error):
                await handleFailedScan(error: error)
            }
        }
    }

    private func handleSuccessfulScan(barcode: String) async {
        let placeholderItemID = cart.addLoadingItem().id

        analytics.track(
            event: .PointOfSale.addItemToCart(
                sourceViewType: .scanner,
                itemType: .loading
            )
        )

        do throws(PointOfSaleBarcodeScanError) {
            let item = try await barcodeScanService.getItem(barcode: barcode)
            if let cartItem = cart.updateLoadingItem(id: placeholderItemID, with: item) {
                analytics.track(
                    event: .PointOfSale.addItemToCart(
                        sourceViewType: .scanner,
                        itemType: .product,
                        productType: .init(cartItem: cartItem)
                    )
                )

                cart.accessibilityFocusedItemID = cartItem.id
            }
        } catch {
            DDLogInfo("Failed to find item by barcode: \(error)")
            if let _ = cart.updateLoadingItem(id: placeholderItemID, with: error) {
                await handleErrorItemAdded(error)
            }
        }
    }

    private func handleFailedScan(error: Error) async {
        let scanError = switch error {
        case HIDBarcodeParserError.scanTooShort(let barcode):
            PointOfSaleBarcodeScanError.scanTooShort(scannedCode: barcode)
        case HIDBarcodeParserError.timedOut(let barcode):
            PointOfSaleBarcodeScanError.timedOut(scannedCode: barcode)
        default:
            PointOfSaleBarcodeScanError.parsingError(underlyingError: error)
        }

        cart.addErrorItem(error: scanError)
        await handleErrorItemAdded(scanError)
    }

    private func handleErrorItemAdded(_ error: PointOfSaleBarcodeScanError) async {
        // Only play a sound and track analytics if the item still exists in the cart.
        await soundPlayer.playSound(.barcodeScanFailure)

        analytics.track(
            event: .PointOfSale.addItemToCart(
                sourceViewType: .scanner,
                itemType: .error,
                error: error
            )
        )
    }
}

// MARK: - Search
extension PointOfSaleAggregateModel {
    func saveSearchTerm(_ term: String, for itemType: POSItemType) {
        searchHistoryService.saveSuccessfulSearch(term: term, for: itemType)
    }
}

// MARK: - Track events
private extension PointOfSaleAggregateModel {
    func trackCustomerInteractionStarted() {
        // At the moment we're assumming that an interaction starts simply when the cart is zero
        // but a more complex logic will be needed for other cases
        if cart.isEmpty {
            collectOrderPaymentAnalyticsTracker.trackCustomerInteractionStarted()
        }
    }

    // Tracks when the order is created successfully
    // pdfdoF-6hn#comment-7625-p2
    func trackOrderSyncState(_ result: Result<SyncOrderState, Error>) {
        switch result {
        case .success(let syncState):
            switch syncState {
            case .newOrder:
                collectOrderPaymentAnalyticsTracker.trackOrderSyncSuccess()
            default:
                break
            }
        case .failure:
            break
        }
    }
}

// MARK: - Payment (delegated to POSPaymentModel)
extension PointOfSaleAggregateModel {
    func connectCardReader() {
        paymentModel.connectCardReader()
    }

    func cancelReconnection() {
        paymentModel.cancelReconnection()
    }

    func disconnectCardReader() {
        paymentModel.disconnectCardReader()
    }

    func updateCardReaderSoftware() {
        paymentModel.updateCardReaderSoftware()
    }

    func startCashPayment() {
        paymentModel.startCashPayment()
    }

    func cancelCashPayment() async {
        await paymentModel.cancelCashPayment()
    }

    func collectCashPayment(changeDueAmount: String?, cashDetails: ReceiptCashDetails? = nil) async throws {
        try await paymentModel.collectCashPayment(changeDueAmount: changeDueAmount, cashDetails: cashDetails)
    }

    func startScanToPayPayment() async {
        await paymentModel.startScanToPayPayment()
    }

    func cancelScanToPayPayment() async {
        await paymentModel.cancelScanToPayPayment()
    }

    func completeScanToPayPayment() async throws {
        try await paymentModel.completeScanToPayPayment()
    }

    func startMarkAsPaidPayment() {
        paymentModel.startMarkAsPaidPayment()
    }

    func cancelMarkAsPaidPayment() async {
        await paymentModel.cancelMarkAsPaidPayment()
    }

    func confirmMarkAsPaidPayment() async throws {
        try await paymentModel.confirmMarkAsPaidPayment()
    }

    func sendReceipt(to emailAddress: String) async throws {
        try await paymentModel.sendReceipt(to: emailAddress)
    }

    func sendReceipt(for receipt: POSPrintableReceipt, to emailAddress: String) async throws {
        try await paymentModel.sendReceipt(for: receipt, to: emailAddress)
    }

    var printableReceipt: POSPrintableReceipt? {
        paymentModel.printableReceipt
    }

    func isCurrentOrder(_ receipt: POSPrintableReceipt) -> Bool {
        paymentModel.isCurrentOrder(receipt)
    }

    /// Refreshes the store's receipt settings so the next printout reflects any changes made this
    /// session. On failure the previously loaded values are kept, so printing still proceeds with the
    /// best available information.
    func refreshReceiptStoreInformation() async {
        await settingsController.storeViewModel.retrievePOSReceiptSettings()
    }

    func printReceipt(_ receipt: POSPrintableReceipt) async throws {
        try await paymentModel.printReceipt(receipt, storeInformation: receiptStoreInformation())
    }

    /// Warms the store's receipt settings (phone/email/returns policy) at POS start so the first
    /// print has values ready without waiting on a fetch. The print flow refreshes these before
    /// printing; this preload keeps a populated fallback for when that refresh fails. No-op when
    /// receipt printing is unavailable; fails gracefully otherwise.
    func preloadReceiptStoreInformation() async {
        guard receiptPrinter != nil else { return }
        await settingsController.storeViewModel.retrievePOSReceiptSettings()
    }

    /// Best-effort store details for the printed receipt header, drawn from the POS settings store
    /// view model. Falls back to the store name / address it exposes when receipt-specific settings
    /// aren't populated.
    private func receiptStoreInformation() -> ReceiptStoreInformation {
        let storeViewModel = settingsController.storeViewModel
        let receiptInformation = storeViewModel.receiptInformation
        return ReceiptStoreInformation(storeName: receiptInformation.storeName ?? storeViewModel.receiptStoreName,
                                       storeAddress: receiptInformation.storeAddress ?? storeViewModel.storeAddress,
                                       phone: receiptInformation.phone,
                                       email: receiptInformation.email,
                                       refundReturnsPolicy: receiptInformation.refundReturnsPolicy)
    }

    func cancelThenCollectPayment() {
        paymentModel.cancelThenCollectPayment()
    }

    func cancelThenCollectPayment() async {
        await paymentModel.cancelThenCollectPayment()
    }

    func cancelCardPaymentsOnboarding() {
        paymentModel.cancelCardPaymentsOnboarding()
    }

    func trackCardPaymentsOnboardingShown() {
        paymentModel.trackCardPaymentsOnboardingShown()
    }

    private func observeCardPaymentAvailability(_ isCardPaymentEnabled: @escaping @MainActor () -> Bool) {
        withObservationTracking {
            _ = isCardPaymentEnabled()
        } onChange: { [weak self] in
            // `onChange` runs before the new value is set.
            Task { @MainActor [weak self] in
                guard let self else { return }
                observeCardPaymentAvailability(isCardPaymentEnabled)
                await paymentModel.cardPaymentAvailabilityChanged()
            }
        }
    }

    private func setupReaderReconnectionObservation() {
        withObservationTracking { [weak self] in
            guard let self else { return }
            switch orderStage {
                case .building:
                    paymentModel.cancelReaderReconnectionObservation()
                case .finalizing:
                    paymentModel.observeReaderReconnection()
            }
        } onChange: { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.setupReaderReconnectionObservation()
            }
        }
    }
}

// MARK: - Order syncing
extension PointOfSaleAggregateModel {
    func checkOut() async {
        checkoutGeneration += 1
        let currentCheckoutGeneration = checkoutGeneration

        collectOrderPaymentAnalyticsTracker.trackCheckoutTapped()
        orderStage = .finalizing
        let syncOrderResult = await orderController.syncOrder(for: cart, retryHandler: { [weak self] in
            await self?.checkOut()
        })
        let orderCreatedAt = ContinuousClock.now

        guard checkoutGeneration == currentCheckoutGeneration else {
            return
        }

        trackOrderSyncState(syncOrderResult)
        await removeMissingProductsFromCatalogAfterSync()

        guard checkoutGeneration == currentCheckoutGeneration else {
            return
        }

        triggerIncrementalSyncIfPriceChanged()
        if case .success(.newOrder) = syncOrderResult {
            await paymentModel.startPayment(orderCreatedAt: orderCreatedAt)
        } else {
            await paymentModel.startPayment()
        }
    }

    /// Triggers an incremental catalog sync if the order response indicates product prices have changed.
    /// The sync updates GRDB, which the cart product observer picks up to update cart item prices reactively.
    private func triggerIncrementalSyncIfPriceChanged() {
        guard case .loaded(_, let order, _) = orderController.orderState else { return }
        guard POSOrderPriceChangeDetector().detectsPriceChange(cart: cart, order: order) else { return }
        guard let catalogSyncCoordinator else { return }

        DDLogInfo("💰 Price change detected from order response — triggering incremental catalog sync")
        let siteID = siteID
        Task {
            try? await catalogSyncCoordinator.performIncrementalSync(for: siteID)
        }
    }

    /// Removes unavailable products from the local catalog after detecting them during order sync
    private func removeMissingProductsFromCatalogAfterSync() async {
        // If we identified specific missing products, remove them from the catalog immediately
        if case .error(.missingProducts(let missingProducts), _) = orderController.orderState.externalState {
            await removeIdentifiedMissingProductsFromCatalog(missingProducts)
        }
    }
}

// MARK: - Cart product observation
private extension PointOfSaleAggregateModel {
    func subscribeToCartProductUpdates() {
        cartProductObserver?.items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updatedItems in
                self?.applyProductUpdatesToCart(updatedItems)
            }
            .store(in: &cancellables)
    }

    func rebuildCartProductObservation() {
        guard let cartProductObserver else { return }

        var productIDs = Set<Int64>()
        var variationIDs = Set<Int64>()

        for item in cart.purchasableItems {
            guard case .loaded(let orderableItem) = item.state else { continue }
            switch orderableItem.id.underlyingType {
            case .product:
                productIDs.insert(orderableItem.id.itemID)
            case .variation:
                variationIDs.insert(orderableItem.id.itemID)
            default:
                break
            }
        }

        cartProductObserver.observe(productIDs: productIDs, variationIDs: variationIDs)
    }

    func applyProductUpdatesToCart(_ observedItems: [POSItem]) {
        let observedOrderables: [POSOrderableItem] = observedItems.compactMap { item in
            switch item {
            case .simpleProduct(let product): return product
            case .variation(let variation): return variation
            default: return nil
            }
        }

        guard !observedOrderables.isEmpty else { return }

        var updatedItems = cart.purchasableItems
        var changed = false

        for (index, cartItem) in updatedItems.enumerated() {
            guard case .loaded(let currentOrderable) = cartItem.state,
                  let observed = observedOrderables.first(where: { $0.id == currentOrderable.id }),
                  currentOrderable.formattedPrice != observed.formattedPrice else {
                continue
            }

            updatedItems[index] = Cart.PurchasableItem(
                id: cartItem.id,
                item: observed,
                title: cartItem.title,
                subtitle: cartItem.subtitle,
                quantity: cartItem.quantity
            )
            changed = true
        }

        if changed {
            cart.purchasableItems = updatedItems
            DDLogInfo("💰 Cart item prices updated from catalog observation")
        }
    }
}

// MARK: - Lifecycle
extension PointOfSaleAggregateModel {
    func pointOfSaleClosed() {
        // Before exiting Point of Sale, we warn the merchant about losing their in-progress order.
        // We need to clear it down as any accidental retention can cause issues especially when reconnecting card readers.
        checkoutGeneration += 1
        orderController.clearOrder()

        // Ideally, we could rely on the POS being deallocated to cancel all these. Since we have memory leak issues,
        // cancelling them explicitly helps reduce the risk of user-visible bugs while we work on the memory leaks.
        paymentModel.tearDown()
        cancellables.forEach { $0.cancel() }

        // Stop the GRDB observation so stale cart IDs are not watched after dismissal.
        cartProductObserver?.observe(productIDs: [], variationIDs: [])
    }
}

// MARK: - Incremental catalog sync on payment success

private extension PointOfSaleAggregateModel {
    private func setupPaymentSuccessObservation() {
        withObservationTracking { [weak self] in
            guard let self else { return }
            if paymentState.isSuccess {
                performIncrementalSync()
            }
        } onChange: { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async {
                self.setupPaymentSuccessObservation()
            }
        }
    }

    private func performIncrementalSync() {
        guard let catalogSyncCoordinator else { return }
        let popularPurchasableItemsController = popularPurchasableItemsController
        let siteID = siteID
        Task {
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    try? await catalogSyncCoordinator.performIncrementalSync(for: siteID)
                }
                group.addTask {
                    await popularPurchasableItemsController.refreshItems(base: .root)
                }
            }
        }
    }

    private func performInitialSyncIfNeeded() {
        guard let catalogSyncCoordinator else { return }
        Task {
            try? await catalogSyncCoordinator.performSmartSync(for: siteID, isBackgroundSync: false)
        }
    }
}

// MARK: - Stale Sync Warning
extension PointOfSaleAggregateModel {
    var staleSyncThresholdDays: Int {
        Constants.staleSyncThresholdDays
    }

    func dismissStaleSyncWarning() {
        isStaleSyncWarningDismissed = true
    }

    func checkStaleSyncStatus() async {
        guard let catalogSyncCoordinator else { return }

        let syncState = await catalogSyncCoordinator.loadLastFullSyncState(for: siteID)
        lastKnownFullSyncDate = syncState.lastFullSyncDate

        trackStaleSyncWarningShownIfNeeded()
    }

    private func trackStaleSyncWarningShownIfNeeded() {
        guard !hasTrackedStaleSyncWarningShown,
              showStaleSyncWarning,
              let syncDate = currentFullSyncState?.lastFullSyncDate ?? lastKnownFullSyncDate else {
            return
        }

        hasTrackedStaleSyncWarningShown = true
        let hours = Int(Date().timeIntervalSince(syncDate) / 3600)
        analytics.track(event: WooAnalyticsEvent.LocalCatalog.staleWarningShown(hoursSinceLastSync: hours))
    }

    private var currentFullSyncState: POSCatalogSyncState? {
        catalogSyncCoordinator?.fullSyncStateModel.state[siteID]
    }
}

// MARK: - Constants
private enum Constants {
    /// Number of days before showing a stale catalog sync warning
    static let staleSyncThresholdDays: Int = 7
}

#if DEBUG
extension PointOfSaleAggregateModel {
    func setPreviewState(paymentState: PointOfSalePaymentState, inlineMessage: PointOfSaleCardPresentPaymentMessageType?) {
        paymentModel.setPreviewState(paymentState: paymentState, inlineMessage: inlineMessage)
    }
}
#endif
