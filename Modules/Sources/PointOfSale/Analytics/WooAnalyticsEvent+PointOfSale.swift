import Foundation
import enum Yosemite.CardPresentPaymentOnboardingState
import enum Yosemite.POSItemType
import enum Yosemite.POSItem
import enum Yosemite.POSSearchMethod
import enum WooFoundation.CurrencyCode
import struct Yosemite.POSSimpleProduct
import struct Yosemite.POSVariation
import enum WooFoundation.CountryCode
import protocol WooFoundation.WooAnalyticsEventPropertyType
import enum Yosemite.CardReaderServiceError
import enum Yosemite.PaymentMethod
import enum Yosemite.RefundAPIError
import struct WooFoundation.WooAnalyticsEvent
import enum WooFoundationCore.WooAnalyticsStat

extension WooAnalyticsEvent {
    public enum PointOfSale {
        /// Event property Key.
        private enum Key {
            static let paymentsOnboardingState = "onboarding_state"
            static let itemType = "item_type"
            static let productType = "product_type"
            static let productsInCart = "products_in_cart"
            static let couponsInCart = "coupons_in_cart"
            static let millisecondsSinceCustomerInteractionStarted = "milliseconds_since_customer_interaction_started"
            static let millisecondsSinceOrderSyncSuccess = "milliseconds_since_order_sync_success"
            static let millisecondsSinceReaderReadyToCollect = "milliseconds_since_reader_ready_to_collect_payment"
            static let millisecondsSinceCardTapped = "milliseconds_since_card_tapped"
            static let checkoutTapCount = "checkout_tap_count"
            static let waitingTime = "waiting_time"
            static let readerConnectedAtCheckout = "reader_connected_at_checkout"
            static let millisecondsWaitingForReaderConnection = "milliseconds_waiting_for_reader_connection"
            static let millisecondsFromOrderSyncToReaderReady = "milliseconds_from_order_sync_to_reader_ready"
            static let readerReadySignal = "reader_ready_signal"
            static let type = "type"
            static let sourceView = "source"
            static let sourceViewType = "source_type"
            static let resultsCount = "results_count"
            static let millisecondsSinceRequestSent = "milliseconds_since_request_sent"
            static let millisecondsSincePrintStarted = "milliseconds_since_print_started"
            static let totalItems = "total_items"
            static let amountNormalized = "amount_normalized"
            static let currency = "currency"
            static let transport = "transport"
            static let cardReaderModel = "card_reader_model"
            static let countryCode = "country"
            static let paymentMethodType = "payment_method_type"
            static let gatewayID = "plugin_slug"
            static let cancellationSource = "cancellation_source"
            static let scanDurationMs = "scan_duration_ms"
            static let barcodeLength = "barcode_length"
            static let failReason = "fail_reason"
            static let scanner = "scanner"
            static let step = "step"
            static let scanValue = "scan_value"
            static let orderID = "order_id"
            static let orderStatus = "order_status"
            static let listPosition = "list_position"
            static let daysSinceCreated = "days_since_created"
            static let pageNumber = "page_number"
            static let reason = "reason"
            static let syncStrategy = "sync_strategy"
            static let posTimeSinceCheckoutStarted = "pos_time_since_checkout_started_ms"
            static let posTimeSinceOrderSyncCompleted = "pos_time_since_order_sync_completed_ms"
            static let posTimeSincePaymentConfirmed = "pos_time_since_payment_confirmed_ms"
            static let searchMethod = "search_method"
            static let resultPosition = "result_position"
            static let deltaFromToday = "delta_from_today"
            static let refundType = "refund_type"
            static let hasReason = "has_reason"
            static let refundStep = "refund_step"
            static let refundFlow = "refund_flow"
            /// Distinct from the `error_code` the `error:` initializer writes from `NSError.code`:
            /// this is the REST rejection code, and the two must not share a key.
            static let apiErrorCode = "api_error_code"
            static let action = "action"
            static let mode = "mode"
            static let isTaxable = "is_taxable"
            static let enabled = "enabled"
            static let method = "method"
            static let enabledBefore = "enabled_before"
            static let enabledAfter = "enabled_after"
            static let settingsOrder = "settings_order"
            static let selectionSource = "selection_source"
            static let eligibleMethods = "eligible_methods"
            static let enabledMethods = "enabled_methods"
            static let cardState = "card_state"
            static let firstButton = "first_button"
            static let secondButton = "second_button"
            static let sheetMethods = "sheet_methods"
        }

        /// Source of the event where the event is triggered
        /// Views: Product, Variation, and Coupon Lists. Cart view and Checkout error.
        ///
        enum SourceView: String {
            case product
            case variation
            case coupon
            case cart
            case error

            init(itemType: POSItemType) {
                switch itemType {
                case .product:
                    self = .product
                case .variation:
                    self = .variation
                case .coupon:
                    self = .coupon
                }
            }

            init(itemListType: ItemListType) {
                switch itemListType {
                case .products:
                    self = .product
                case .coupons:
                    self = .coupon
                }
            }
        }

        /// The state of the view where the event is triggered.
        /// E.g. product list, procuct search, or product pre-search view where popular searches are shown.
        ///
        enum SourceViewType: String {
            case list
            case search
            case preSearch = "pre_search"
            case scanner

            init(isSearching: Bool, searchTerm: String = "") {
                switch (isSearching, searchTerm.isEmpty) {
                case (false, _):
                    self = .list
                case (true, true):
                    self = .preSearch
                case (true, false):
                    self = .search
                }
            }
        }

        /// Types of high-level items supported in the POS
        ///
        enum ItemType: String {
            case product
            case coupon
            case customAmount = "custom_amount"
            case loading
            case error

            init(cartItem: Cart.PurchasableItem) {
                switch cartItem.state {
                case .loaded:
                    self = .product
                case .loading:
                    self = .loading
                case .error:
                    self = .error
                }
            }
        }

        /// Types of products supported in the POS
        ///
        enum CartItemProductType: String {
            case simple
            case variation

            init?(cartItem: Cart.PurchasableItem) {
                guard case let .loaded(item) = cartItem.state else {
                    return nil
                }

                if item is POSSimpleProduct {
                    self = .simple
                } else if item is POSVariation {
                    self = .variation
                } else {
                    return nil
                }
            }
        }

        static func paymentsOnboardingShown() -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSalePaymentsOnboardingShown, properties: [:])
        }

        static func paymentsOnboardingDismissed(onboardingState: CardPresentPaymentOnboardingState) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSalePaymentsOnboardingDismissed,
                              properties: [Key.paymentsOnboardingState: onboardingState.reasonForAnalytics])
        }

        static func addItemToCart(
            sourceView: WooAnalyticsEvent.PointOfSale.SourceView? = nil,
            sourceViewType: WooAnalyticsEvent.PointOfSale.SourceViewType,
            itemType: WooAnalyticsEvent.PointOfSale.ItemType,
            productType: WooAnalyticsEvent.PointOfSale.CartItemProductType? = nil,
            resultPosition: Int? = nil,
            error: Error? = nil
        ) -> WooAnalyticsEvent {
            var properties: [String: String] = [
                Key.sourceViewType: sourceViewType.rawValue,
                Key.itemType: itemType.rawValue
            ]

            if let sourceView {
                properties[Key.sourceView] = sourceView.rawValue
            }

            if let productType {
                properties[Key.productType] = productType.rawValue
            }

            if let resultPosition {
                properties[Key.resultPosition] = "\(resultPosition)"
            }

            return WooAnalyticsEvent(
                statName: .pointOfSaleAddItemToCart,
                properties: properties,
                error: error
            )
        }

        /// Mode in which the custom amount form was submitted.
        ///
        enum CustomAmountMode: String {
            case add
            case edit
        }

        static func customAmountSubmitted(
            mode: CustomAmountMode,
            isTaxable: Bool
        ) -> WooAnalyticsEvent {
            WooAnalyticsEvent(
                statName: .pointOfSaleCustomAmountSubmitted,
                properties: [
                    Key.mode: mode.rawValue,
                    Key.isTaxable: isTaxable
                ]
            )
        }

        static func itemRemovedFromCart(
            sourceView: WooAnalyticsEvent.PointOfSale.SourceView,
            itemType: WooAnalyticsEvent.PointOfSale.ItemType,
            productType: WooAnalyticsEvent.PointOfSale.CartItemProductType? = nil
        ) -> WooAnalyticsEvent {
            var properties: [String: String] = [
                Key.sourceView: sourceView.rawValue,
                Key.itemType: itemType.rawValue
            ]

            if let productType {
                properties[Key.productType] = productType.rawValue
            }

            return WooAnalyticsEvent(
                statName: .pointOfSaleItemRemovedFromCart,
                properties: properties
            )
        }

        static func checkoutTapped(purchasableItemsInCart: Int, couponsInCart: Int) -> WooAnalyticsEvent {
            WooAnalyticsEvent(
                statName: .pointOfSaleCheckoutTapped,
                properties: [
                    Key.productsInCart: purchasableItemsInCart,
                    Key.couponsInCart: couponsInCart
                ]
            )
        }

        /// Android also sends `collection_started` for Tap to Pay, which has no input request there.
        ///
        public enum ReaderReadySignal: String {
            case inputRequested = "input_requested"
        }

        /// Values that are `nil` are left out of the event, and so are negative durations.
        ///
        public struct ReaderReadyTiming: Equatable {
            /// Whether a reader was connected when the customer interaction started.
            public let readerConnectedAtCheckout: Bool?
            /// From the customer interaction start to the first reader connection, when it was not connected at the start.
            public let millisecondsWaitingForReaderConnection: Int?
            /// From the latest of order sync, reader connection and the attempt start, to the reader being ready for a card.
            public let millisecondsFromOrderSyncToReaderReady: Int?
            public let readerReadySignal: ReaderReadySignal?

            public init(readerConnectedAtCheckout: Bool? = nil,
                        millisecondsWaitingForReaderConnection: Int? = nil,
                        millisecondsFromOrderSyncToReaderReady: Int? = nil,
                        readerReadySignal: ReaderReadySignal? = nil) {
                self.readerConnectedAtCheckout = readerConnectedAtCheckout
                self.millisecondsWaitingForReaderConnection = millisecondsWaitingForReaderConnection
                self.millisecondsFromOrderSyncToReaderReady = millisecondsFromOrderSyncToReaderReady
                self.readerReadySignal = readerReadySignal
            }

            var properties: [String: WooAnalyticsEventPropertyType] {
                var properties: [String: WooAnalyticsEventPropertyType] = [:]
                properties[Key.readerConnectedAtCheckout] = readerConnectedAtCheckout.map { String($0) }
                properties[Key.millisecondsWaitingForReaderConnection] = millisecondsWaitingForReaderConnection.flatMap { $0 >= 0 ? $0 : nil }
                properties[Key.millisecondsFromOrderSyncToReaderReady] = millisecondsFromOrderSyncToReaderReady.flatMap { $0 >= 0 ? $0 : nil }
                properties[Key.readerReadySignal] = readerReadySignal?.rawValue
                return properties
            }
        }

        /// Tracks the time elapsed preparing reader for payment, after successful order creation
        /// - Parameter waitingTime: Elapsed time in seconds from Order creation to card ready for payment
        /// - Parameter readerReadyTiming: Connection state at checkout and the split connection and preparation intervals
        ///
        public static func cardReaderReadyForCardPayment(waitingTime: Double,
                                                         readerReadyTiming: ReaderReadyTiming = ReaderReadyTiming()) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleReaderReadyForCardPayment,
                              properties: readerReadyTiming.properties.merging([Key.waitingTime: "\(waitingTime)"],
                                                                               uniquingKeysWith: { _, new in new }))
        }

        /// Adds a fresh timing snapshot without changing legacy payment properties.
        public static func withCheckoutTiming(_ event: WooAnalyticsEvent,
                                              syncStrategy: POSCheckoutCatalogStrategy,
                                              millisecondsSinceCheckoutStarted: Int?,
                                              millisecondsSinceOrderSyncCompleted: Int?,
                                              millisecondsSincePaymentConfirmed: Int?) -> WooAnalyticsEvent {
            var properties = event.properties
            properties[Key.syncStrategy] = syncStrategy.rawValue
            let timings = [
                Key.posTimeSinceCheckoutStarted: millisecondsSinceCheckoutStarted,
                Key.posTimeSinceOrderSyncCompleted: millisecondsSinceOrderSyncCompleted,
                Key.posTimeSincePaymentConfirmed: millisecondsSincePaymentConfirmed
            ]
            for (key, value) in timings {
                if let value, value >= 0 {
                    properties[key] = value
                } else {
                    properties.removeValue(forKey: key)
                }
            }
            return WooAnalyticsEvent(statName: event.statName, properties: properties, error: event.error)
        }

        public static func cardPresentCollectPaymentSuccess(forGatewayID: String?,
                                                     countryCode: CountryCode,
                                                     paymentMethod: PaymentMethod,
                                                     cardReaderModel: String?,
                                                     order: POSPaymentAnalyticsOrder,
                                                     transport: String,
                                                     millisecondsSinceCustomerIteractionStarted: Double,
                                                     millisecondsSinceOrderSyncSuccess: Double,
                                                     millisecondsSinceReaderReadyToCollect: Double,
                                                     millisecondsSinceCardTapped: Double,
                                                     checkoutTapCount: Int,
                                                     readerReadyTiming: ReaderReadyTiming = ReaderReadyTiming()) -> WooAnalyticsEvent {
            let baseProperties = paymentProperties(for: order).merging(readerReadyTiming.properties, uniquingKeysWith: { _, new in new })
            return WooAnalyticsEvent(statName: .collectPaymentSuccess, properties: baseProperties.merging([
                Key.transport: transport,
                Key.cardReaderModel: readerModel(for: cardReaderModel),
                Key.countryCode: countryCode.rawValue,
                Key.gatewayID: safeGatewayID(for: forGatewayID),
                Key.paymentMethodType: analyticsValue(for: paymentMethod),
                Key.millisecondsSinceCustomerInteractionStarted: "\(millisecondsSinceCustomerIteractionStarted)",
                Key.millisecondsSinceOrderSyncSuccess: "\(millisecondsSinceOrderSyncSuccess)",
                Key.millisecondsSinceReaderReadyToCollect: "\(millisecondsSinceReaderReadyToCollect)",
                Key.millisecondsSinceCardTapped: "\(millisecondsSinceCardTapped)",
                Key.checkoutTapCount: "\(checkoutTapCount)"
            ], uniquingKeysWith: { _, new in new }))
        }

        /// Tracked when a card present payment fails in POS.
        ///
        public static func cardPresentCollectPaymentFailed(forGatewayID: String?,
                                                           error: Error,
                                                           countryCode: CountryCode,
                                                           cardReaderModel: String?,
                                                           millisecondsSinceCustomerIteractionStarted: Double,
                                                           millisecondsSinceOrderSyncSuccess: Double,
                                                           millisecondsSinceReaderReadyToCollect: Double,
                                                           millisecondsSinceCardTapped: Double,
                                                           checkoutTapCount: Int,
                                                           readerReadyTiming: ReaderReadyTiming = ReaderReadyTiming()) -> WooAnalyticsEvent {
            let paymentMethodType: String? = {
                guard case let CardReaderServiceError.paymentCaptureWithPaymentMethod(_, paymentMethodType, _) = error else {
                    return nil
                }
                return paymentMethodType == .interacPresent ? "card_interac" : "card"
            }()
            let properties: [String: WooAnalyticsEventPropertyType] = [
                Key.cardReaderModel: readerModel(for: cardReaderModel),
                Key.countryCode: countryCode.rawValue,
                Key.gatewayID: safeGatewayID(for: forGatewayID),
                Key.paymentMethodType: paymentMethodType,
                Key.millisecondsSinceCustomerInteractionStarted: "\(millisecondsSinceCustomerIteractionStarted)",
                Key.millisecondsSinceOrderSyncSuccess: "\(millisecondsSinceOrderSyncSuccess)",
                Key.millisecondsSinceReaderReadyToCollect: "\(millisecondsSinceReaderReadyToCollect)",
                Key.millisecondsSinceCardTapped: "\(millisecondsSinceCardTapped)",
                Key.checkoutTapCount: "\(checkoutTapCount)"
            ].compactMapValues { $0 }
            return WooAnalyticsEvent(statName: .collectPaymentFailed,
                                     properties: properties.merging(readerReadyTiming.properties, uniquingKeysWith: { current, _ in current }),
                                     error: error)
        }

        /// Tracked when a card present payment is cancelled in POS.
        ///
        public static func cardPresentCollectPaymentCanceled(forGatewayID: String?,
                                                             countryCode: CountryCode,
                                                             cardReaderModel: String?,
                                                             cancellationSource: String,
                                                             checkoutTapCount: Int) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .collectPaymentCanceled, properties: [
                Key.cardReaderModel: readerModel(for: cardReaderModel),
                Key.countryCode: countryCode.rawValue,
                Key.gatewayID: safeGatewayID(for: forGatewayID),
                Key.cancellationSource: cancellationSource,
                Key.checkoutTapCount: "\(checkoutTapCount)"
            ])
        }

        public static func interacCollectPaymentSuccess(from cardSuccess: WooAnalyticsEvent) -> WooAnalyticsEvent {
            let keys: Set<String> = [
                Key.cardReaderModel, Key.countryCode, Key.gatewayID, Key.checkoutTapCount, Key.syncStrategy,
                Key.millisecondsSinceCustomerInteractionStarted, Key.millisecondsSinceOrderSyncSuccess,
                Key.millisecondsSinceReaderReadyToCollect, Key.millisecondsSinceCardTapped,
                Key.posTimeSinceCheckoutStarted, Key.posTimeSinceOrderSyncCompleted, Key.posTimeSincePaymentConfirmed,
                Key.readerConnectedAtCheckout, Key.millisecondsWaitingForReaderConnection,
                Key.millisecondsFromOrderSyncToReaderReady, Key.readerReadySignal
            ]
            return WooAnalyticsEvent(statName: .collectInteracPaymentSuccess, properties: cardSuccess.properties.filter { keys.contains($0.key) })
        }

        static func analyticsValue(for paymentMethod: PaymentMethod) -> String {
            switch paymentMethod {
            case .card, .cardPresent:
                return "card"
            case .interacPresent:
                return "card_interac"
            case .unknown:
                return "unknown"
            }
        }

        public static func cashCollectPaymentSuccess(order: POSPaymentAnalyticsOrder,
                                                     countryCode: CountryCode,
                                                     millisecondsSinceCustomerIteractionStarted: Double) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleCashCollectPaymentSuccess, properties: paymentProperties(for: order).merging([
                Key.countryCode: countryCode.rawValue,
                Key.paymentMethodType: "cash",
                Key.millisecondsSinceCustomerInteractionStarted: "\(millisecondsSinceCustomerIteractionStarted)",
            ], uniquingKeysWith: { _, new in new }))
        }

        public static func scanToPayCollectPaymentSuccess(order: POSPaymentAnalyticsOrder,
                                                          countryCode: CountryCode,
                                                          millisecondsSinceCustomerIteractionStarted: Double) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleScanToPayCollectPaymentSuccess, properties: paymentProperties(for: order).merging([
                Key.countryCode: countryCode.rawValue,
                Key.paymentMethodType: "scan_to_pay",
                Key.gatewayID: order.paymentMethodID.isEmpty ? "unknown" : order.paymentMethodID,
                Key.millisecondsSinceCustomerInteractionStarted: "\(millisecondsSinceCustomerIteractionStarted)",
            ], uniquingKeysWith: { _, new in new }))
        }

        private static func paymentProperties(for order: POSPaymentAnalyticsOrder) -> [String: WooAnalyticsEventPropertyType] {
            var properties: [String: WooAnalyticsEventPropertyType] = [
                Key.orderID: order.orderID,
                Key.currency: order.currency
            ]
            let total = NSDecimalNumber(string: order.total, locale: Locale(identifier: "en_US_POSIX"))
            if total != .notANumber, let currency = CurrencyCode(rawValue: order.currency) {
                properties[Key.amountNormalized] = total.multiplying(by: NSDecimalNumber(value: currency.smallestCurrencyUnitMultiplier)).intValue
            }
            return properties
        }

        public static func markAsPaidSuccess(order: POSPaymentAnalyticsOrder,
                                             countryCode: CountryCode,
                                             millisecondsSinceCustomerIteractionStarted: Double) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleMarkAsPaidSuccess, properties: paymentProperties(for: order).merging([
                Key.countryCode: countryCode.rawValue,
                Key.paymentMethodType: "mark_as_paid",
                Key.gatewayID: "other",
                Key.millisecondsSinceCustomerInteractionStarted: "\(millisecondsSinceCustomerIteractionStarted)",
            ], uniquingKeysWith: { _, new in new }))
        }

        static func searchButtonTapped(itemListType: ItemListType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(
                statName: .pointOfSaleSearchButtonTapped,
                properties: [Key.sourceView: SourceView(itemListType: itemListType).rawValue]
            )
        }

        static func itemsHeaderTapped(itemListType: ItemListType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(
                statName: .pointOfSaleItemsHeaderTapped,
                properties: [Key.type: SourceView(itemListType: itemListType).rawValue]
            )
        }

        static func preSearchRecentTermTapped(itemListType: ItemListType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(
                statName: .pointOfSalePreSearchRecentTermTapped,
                properties: [Key.sourceView: SourceView(itemListType: itemListType).rawValue]
            )
        }

        static func itemsPullToRefresh(
            sourceView: WooAnalyticsEvent.PointOfSale.SourceView,
            sourceViewType: WooAnalyticsEvent.PointOfSale.SourceViewType
        ) -> WooAnalyticsEvent {
            WooAnalyticsEvent(
                statName: .pointOfSaleItemsPullToRefresh,
                properties: [Key.sourceView: sourceView.rawValue, Key.sourceViewType: sourceViewType.rawValue]
            )
        }

        static func itemsNextPageLoaded(
            sourceView: WooAnalyticsEvent.PointOfSale.SourceView,
            sourceViewType: WooAnalyticsEvent.PointOfSale.SourceViewType
        ) -> WooAnalyticsEvent {
            WooAnalyticsEvent(
                statName: .pointOfSaleItemsNextPageLoaded,
                properties: [Key.sourceView: sourceView.rawValue, Key.sourceViewType: sourceViewType.rawValue]
            )
        }

        static func pointOfSaleSearchRemoteResultsFetched(itemType: POSItemType,
                                                          resultsCount: Int,
                                                          millisecondsSinceRequestSent: Int) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleSearchRemoteResultsFetched,
                              properties: [
                                Key.sourceView: SourceView(itemType: itemType).rawValue,
                                Key.resultsCount: "\(resultsCount)",
                                Key.millisecondsSinceRequestSent: "\(millisecondsSinceRequestSent)",
                                Key.searchMethod: POSSearchMethod.remote.rawValue
                              ])
        }

        static func pointOfSaleSearchResultsFetched(source: String,
                                                    resultsCount: Int,
                                                    millisecondsSinceRequestSent: Int,
                                                    searchMethod: String) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleSearchResultsFetched,
                              properties: [
                                Key.sourceView: source,
                                Key.resultsCount: "\(resultsCount)",
                                Key.millisecondsSinceRequestSent: "\(millisecondsSinceRequestSent)",
                                Key.searchMethod: searchMethod
                              ])
        }

        static func pointOfSaleItemsFetched(itemType: POSItemType,
                                            totalItems: Int) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleItemsFetched,
                              properties: [
                                Key.sourceView: SourceView(itemType: itemType).rawValue,
                                Key.totalItems: "\(totalItems)"
                              ])
        }

        static func barcodeScanningSuccess(scanDurationMs: Int, barcodeLength: Int) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScanningSuccess,
                              properties: [
                                Key.scanDurationMs: "\(scanDurationMs)",
                                Key.barcodeLength: "\(barcodeLength)"
                              ])
        }

        static func barcodeScanningFailed(scanDurationMs: Int, barcodeLength: Int, failReason: String) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScanningFailed,
                              properties: [
                                Key.scanDurationMs: "\(scanDurationMs)",
                                Key.barcodeLength: "\(barcodeLength)",
                                Key.failReason: failReason
                              ])
        }

        static func barcodeScannerSetupScannerSelected(scanner: PointOfSaleBarcodeScannerType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScannerSetupScannerSelected,
                              properties: [Key.scanner: scanner.analyticsName])
        }

        static func barcodeScannerSetupNextTapped(scanner: PointOfSaleBarcodeScannerType, step: String) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScannerSetupNextTapped,
                              properties: [
                                Key.scanner: scanner.analyticsName,
                                Key.step: step
                              ])
        }

        static func barcodeScannerSetupBackTapped(scanner: PointOfSaleBarcodeScannerType, step: String) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScannerSetupBackTapped,
                              properties: [
                                Key.scanner: scanner.analyticsName,
                                Key.step: step
                              ])
        }

        static func barcodeScannerSetupOpenSystemSettingsTapped(scanner: PointOfSaleBarcodeScannerType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScannerSetupOpenSystemSettingsTapped,
                              properties: [Key.scanner: scanner.analyticsName])
        }

        static func barcodeScannerSetupTestScanSuccess(scanner: PointOfSaleBarcodeScannerType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScannerSetupTestScanSuccess,
                              properties: [Key.scanner: scanner.analyticsName])
        }

        static func barcodeScannerSetupTestScanFailed(scanner: PointOfSaleBarcodeScannerType, scanValue: String) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScannerSetupTestScanFailed,
                              properties: [
                                Key.scanner: scanner.analyticsName,
                                Key.scanValue: scanValue
                              ])
        }

        static func barcodeScannerSetupTestScanTimedOut(scanner: PointOfSaleBarcodeScannerType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScannerSetupTestScanTimedOut,
                              properties: [Key.scanner: scanner.analyticsName])
        }

        static func barcodeScannerSetupDismissed(scanner: PointOfSaleBarcodeScannerType? = nil, step: String? = nil) -> WooAnalyticsEvent {
            var properties: [String: String] = [:]
            if let scanner {
                properties[Key.scanner] = scanner.analyticsName
            }
            if let step {
                properties[Key.step] = step
            }
            return WooAnalyticsEvent(statName: .pointOfSaleBarcodeScannerSetupDismissed,
                                     properties: properties)
        }

        static func barcodeScannerSetupRetryTapped(scanner: PointOfSaleBarcodeScannerType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScannerSetupRetryTapped,
                              properties: [Key.scanner: scanner.analyticsName])
        }

        static func barcodeScannerSetupScannerConnected(scanner: PointOfSaleBarcodeScannerType) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleBarcodeScannerSetupScannerConnected,
                              properties: [Key.scanner: scanner.analyticsName])
        }

        // MARK: - Receipt Printer Analytics Events

        static func receiptPrinterSetupStarted(source: POSPrinterSetupSource) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleReceiptPrinterSetupStarted,
                              properties: [Key.sourceView: source.rawValue])
        }

        static func receiptPrinterConnected(source: POSPrinterSetupSource?) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleReceiptPrinterConnected,
                              properties: source.map { [Key.sourceView: $0.rawValue] } ?? [:])
        }

        static func receiptPrintSuccess(millisecondsSincePrintStarted: Int) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .receiptPrintSuccess,
                              properties: [Key.millisecondsSincePrintStarted: "\(millisecondsSincePrintStarted)"])
        }

        static func receiptPrintFailed(millisecondsSincePrintStarted: Int, error: Error) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .receiptPrintFailed,
                              properties: [Key.millisecondsSincePrintStarted: "\(millisecondsSincePrintStarted)"],
                              error: error)
        }

        // MARK: - Orders Analytics Events

        static func ordersMenuItemTapped() -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOrdersMenuItemTapped, properties: [:])
        }

        static func ordersListPullToRefresh() -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOrdersListPullToRefresh, properties: [:])
        }

        static func ordersListFetched(millisecondsSinceRequestSent: Int) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOrdersListFetched,
                              properties: [Key.millisecondsSinceRequestSent: "\(millisecondsSinceRequestSent)"])
        }

        static func ordersListNextPageLoaded(pageNumber: Int) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOrdersListNextPageLoaded,
                              properties: [Key.pageNumber: "\(pageNumber)"])
        }

        static func ordersListRowTapped(orderID: Int64,
                                        orderStatus: String,
                                        listPosition: Int,
                                        orderCreatedDate: Date,
                                        siteTimezone: TimeZone) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOrdersListRowTapped,
                              properties: [
                                Key.orderID: "\(orderID)",
                                Key.orderStatus: orderStatus,
                                Key.listPosition: "\(listPosition)",
                                Key.daysSinceCreated: "\(daysSinceCreated(from: orderCreatedDate, using: siteTimezone))"
                              ])
        }

        static func ordersListSearchButtonTapped() -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOrdersListSearchButtonTapped, properties: [:])
        }

        static func ordersListSearchResultsFetched(millisecondsSinceRequestSent: Int) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOrdersListSearchResultsFetched,
                              properties: [Key.millisecondsSinceRequestSent: "\(millisecondsSinceRequestSent)"])
        }

        static func orderDetailsLoaded(orderID: Int64,
                                       orderStatus: String,
                                       orderCreatedDate: Date,
                                       siteTimezone: TimeZone) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOrderDetailsLoaded,
                              properties: [
                                Key.orderID: "\(orderID)",
                                Key.orderStatus: orderStatus,
                                Key.daysSinceCreated: "\(daysSinceCreated(from: orderCreatedDate, using: siteTimezone))"
                              ])
        }

        static func orderDetailsEmailReceiptTapped() -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOrderDetailsEmailReceiptTapped, properties: [:])
        }

        static func ordersListLoaded() -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOrdersListLoaded, properties: [:])
        }

        // MARK: - Checkout Outdated Item Detection Events

        static func checkoutOutdatedItemDetectedScreenShown(
            reason: String,
            syncStrategy: String
        ) -> WooAnalyticsEvent {
            WooAnalyticsEvent(
                statName: .pointOfSaleCheckoutOutdatedItemDetectedScreenShown,
                properties: [
                    Key.reason: reason,
                    Key.syncStrategy: syncStrategy
                ]
            )
        }

        static func checkoutOutdatedItemDetectedEditOrderTapped(
            reason: String,
            syncStrategy: String
        ) -> WooAnalyticsEvent {
            WooAnalyticsEvent(
                statName: .pointOfSaleCheckoutOutdatedItemDetectedEditOrderTapped,
                properties: [
                    Key.reason: reason,
                    Key.syncStrategy: syncStrategy
                ]
            )
        }

        static func checkoutOutdatedItemDetectedRemoveTapped(
            reason: String,
            syncStrategy: String
        ) -> WooAnalyticsEvent {
            WooAnalyticsEvent(
                statName: .pointOfSaleCheckoutOutdatedItemDetectedRemoveTapped,
                properties: [
                    Key.reason: reason,
                    Key.syncStrategy: syncStrategy
                ]
            )
        }
        // MARK: - Refund Flow

        static func refundFlowStarted() -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleRefundFlowStarted, properties: [:])
        }

        static func refundConfirmTapped(refundType: String, hasReason: Bool) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleRefundConfirmTapped, properties: [
                Key.refundType: refundType,
                Key.hasReason: hasReason
            ])
        }

        static func refundProcessingStarted(flow: POSRefundReviewData.CalculationFlow) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleRefundProcessingStarted, properties: [
                Key.refundFlow: flow.rawValue
            ])
        }

        static func refundProcessingSuccess(flow: POSRefundReviewData.CalculationFlow) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleRefundProcessingSuccess, properties: [
                Key.refundFlow: flow.rawValue
            ])
        }

        static func refundProcessingFailed(error: Error, flow: POSRefundReviewData.CalculationFlow) -> WooAnalyticsEvent {
            var properties: [String: WooAnalyticsEventPropertyType] = [
                Key.refundFlow: flow.rawValue
            ]
            // The wire code separates deterministic server rejections (`woocommerce_rest_*`) from
            // transport failures, which `error_description` alone cannot do — it is localized to
            // the store and varies by message. Omitted rather than sent empty when there is none.
            if let code = RefundAPIError.restErrorCode(from: error) {
                properties[Key.apiErrorCode] = code
            }
            return WooAnalyticsEvent(statName: .pointOfSaleRefundProcessingFailed, properties: properties, error: error)
        }

        enum RefundStep: String {
            case selectItems = "select_items"
            case reviewRefund = "review_refund"
            case confirmRefund = "confirm_refund"
        }

        static func refundFlowAborted(step: RefundStep) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleRefundFlowAborted, properties: [
                Key.refundStep: step.rawValue
            ])
        }

        static func refundSelectAllTapped(action: String) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleRefundSelectAllTapped, properties: [
                Key.action: action
            ])
        }

        /// `enabled` is sent as `"true"`/`"false"`, matching Android.
        static func paymentSuccessSoundToggled(isEnabled: Bool) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSalePaymentSuccessSoundToggled, properties: [
                Key.enabled: String(isEnabled)
            ])
        }

        /// `source` is nil for checkouts that don't follow the merchant's payment method settings.
        static func checkoutMethodTapped(_ method: POSNonCardPaymentMethod, source: POSPaymentSelectionSource?) -> WooAnalyticsEvent {
            let statName: WooAnalyticsStat = switch method {
            case .cash: .pointOfSaleCheckoutCashPaymentTapped
            case .scanToPay: .pointOfSaleCheckoutScanToPayPaymentTapped
            case .markAsPaid: .pointOfSaleCheckoutMarkAsPaidTapped
            }
            return WooAnalyticsEvent(statName: statName, properties: properties(for: source))
        }

        static func checkoutTapToPayTapped(source: POSPaymentSelectionSource?) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleCheckoutTapToPayTapped, properties: properties(for: source))
        }

        private static func properties(for source: POSPaymentSelectionSource?) -> [String: WooAnalyticsEventPropertyType] {
            guard let source else { return [:] }
            return [Key.selectionSource: source.rawValue]
        }

        static func checkoutPaymentMethodsShown(_ impression: POSCheckoutImpression) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleCheckoutPaymentMethodsShown, properties: [
                Key.orderID: impression.orderID,
                Key.eligibleMethods: impression.eligibleMethods.joined(separator: ","),
                Key.enabledMethods: impression.enabledMethods.joined(separator: ","),
                Key.cardState: impression.cardState,
                Key.firstButton: impression.firstButton,
                Key.secondButton: impression.secondButton,
                Key.sheetMethods: impression.sheetMethods.joined(separator: ",")
            ])
        }

        static func otherPaymentMethodsTapped(orderID: Int64, sheetMethods: [POSNonCardPaymentMethod]) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleOtherPaymentMethodsTapped, properties: [
                Key.orderID: orderID,
                Key.sheetMethods: sheetMethods.map(\.analyticsValue).joined(separator: ",")
            ])
        }

        /// Has no payment method, because nothing was paid.
        static func freeOrderCompleted(orderID: Int64) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSaleFreeOrderCompleted, properties: [Key.orderID: orderID])
        }

        enum PaymentMethodsChange: String {
            case enable
            case disable
            case reorder
        }

        /// `settings_order` lists the methods that can be reordered, including the ones that are turned off.
        static func paymentMethodsChanged(action: PaymentMethodsChange,
                                          method: POSPaymentMethodSetting,
                                          from previous: POSPaymentMethodPreferences,
                                          to updated: POSPaymentMethodPreferences) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .pointOfSalePaymentMethodsChanged, properties: [
                Key.action: action.rawValue,
                Key.method: method.analyticsValue,
                Key.enabledBefore: String(previous.isEnabled(method)),
                Key.enabledAfter: String(updated.isEnabled(method)),
                Key.settingsOrder: updated.nonCardMethodOrder.map(\.analyticsValue).joined(separator: ",")
            ])
        }
    }
}

private extension POSPaymentMethodSetting {
    var analyticsValue: String {
        switch self {
        case .card: "card"
        case .nonCard(let method): method.analyticsValue
        }
    }
}

extension POSNonCardPaymentMethod {
    var analyticsValue: String {
        switch self {
        case .cash: "cash"
        case .scanToPay: "scan_to_pay"
        case .markAsPaid: "mark_as_paid"
        }
    }
}

private extension WooAnalyticsEvent.PointOfSale {
    static func readerModel(for connectedReaderModel: String?) -> String {
        connectedReaderModel ?? "none_connected"
    }

    static func safeGatewayID(for gatewayID: String?) -> String {
        gatewayID ?? "unknown"
    }

    static func daysSinceCreated(from date: Date, using siteTimezone: TimeZone) -> Int {
        var calendar = Calendar.current
        calendar.timeZone = siteTimezone
        return calendar.dateComponents([.day], from: date, to: Date()).day ?? 0
    }
}
