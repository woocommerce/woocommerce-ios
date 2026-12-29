import Foundation
import protocol Yosemite.POSOrderableItem
import enum Yosemite.POSItem
import struct Yosemite.POSCoupon
import enum Yosemite.PointOfSaleBarcodeScanError
import struct Yosemite.POSCustomAmount
import struct Yosemite.POSItemIdentifier

struct Cart {
    var purchasableItems: [Cart.PurchasableItem] = []
    var coupons: [Cart.CouponItem] = []
    var customAmounts: [POSCustomAmount] = []

    var accessibilityFocusedItemID: UUID? = nil
    /// The cart row created by the latest barcode scan. A new ID is assigned for every scan,
    /// including repeated scans of the same barcode and scans that produce an error row.
    var latestScannedItemID: UUID? = nil
}

protocol CartItem {
    var id: UUID { get }
    var posItemIdentifier: POSItemIdentifier { get }
    var type: CartItemType { get }
}

enum CartItemType: CaseIterable {
    case purchasableItem
    case coupon
    case customAmount
}

extension Cart {
    struct PurchasableItem: CartItem {
        let id: UUID
        let title: String
        let subtitle: String?
        let quantity: Int
        let type: CartItemType = .purchasableItem
        let state: ItemState
        let accessibilityLabel: String?

        enum ItemState {
            case loaded(POSOrderableItem)
            case loading
            case error
        }

        var posItemIdentifier: POSItemIdentifier {
            switch state {
            case .loaded(let item):
                return item.id
            case .loading:
                return POSItemIdentifier(underlyingType: .loading, itemID: 0)
            case .error:
                return POSItemIdentifier(underlyingType: .error, itemID: 0)
            }
        }

        var formattedPrice: String? {
            switch state {
            case .loaded(let item):
                return item.formattedPrice
            case .loading, .error:
                return nil
            }
        }

        init(id: UUID, title: String, subtitle: String?, quantity: Int, state: ItemState, accessibilityLabel: String? = nil) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.quantity = quantity
            self.state = state
            self.accessibilityLabel = accessibilityLabel
        }

        init(id: UUID, item: POSOrderableItem, title: String, subtitle: String?, quantity: Int) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.quantity = quantity
            self.state = .loaded(item)
            self.accessibilityLabel = nil
        }

        static func loading(id: UUID) -> PurchasableItem {
            PurchasableItem(
                id: id,
                title: "Loading...",
                subtitle: nil,
                quantity: 1,
                state: .loading
            )
        }
    }

    struct CouponItem: CartItem {
        let id: UUID
        let posItemIdentifier: POSItemIdentifier
        let code: String
        let summary: String
        /// Whether the coupon discounts the whole cart (as opposed to specific products
        /// or categories). Used to warn that custom amounts are excluded from the discount.
        let appliesToWholeCart: Bool
        /// Whether the coupon could discount custom amounts. Only plugin-provided types can.
        let mayDiscountCustomAmounts: Bool
        let type: CartItemType = .coupon

        init(id: UUID,
             posItemIdentifier: POSItemIdentifier,
             code: String,
             summary: String,
             appliesToWholeCart: Bool = false,
             mayDiscountCustomAmounts: Bool = false) {
            self.id = id
            self.posItemIdentifier = posItemIdentifier
            self.code = code
            self.summary = summary
            self.appliesToWholeCart = appliesToWholeCart
            self.mayDiscountCustomAmounts = mayDiscountCustomAmounts
        }

        init(_ coupon: POSCoupon) {
            self.init(id: UUID(),
                      posItemIdentifier: coupon.id,
                      code: coupon.code,
                      summary: coupon.summary,
                      appliesToWholeCart: coupon.appliesToWholeCart,
                      mayDiscountCustomAmounts: coupon.mayDiscountCustomAmounts)
        }
    }
}

// MARK: - Helper Methods

extension Cart {
    mutating func add(_ posItem: POSItem) {
        if let purchasableItem = createPurchasableItem(from: posItem) {
            purchasableItems.insert(purchasableItem, at: purchasableItems.startIndex)
        } else if case .coupon(let coupon) = posItem {
            coupons.insert(Cart.CouponItem(coupon), at: coupons.startIndex)
        }
    }

    func createPurchasableItem(from posItem: POSItem, id: UUID = UUID(), quantity: Int = 1) -> Cart.PurchasableItem? {
        switch posItem {
        case .simpleProduct(let simpleProduct):
            return PurchasableItem(id: id, item: simpleProduct, title: simpleProduct.name, subtitle: nil, quantity: quantity)
        case .variation(let variation):
            return PurchasableItem(id: id,
                                   item: variation,
                                   title: variation.parentProductName,
                                   subtitle: variation.name.isEmpty ? nil : variation.name,
                                   quantity: quantity)
        case .searchResultVariation(let variation, _):
            return PurchasableItem(id: id,
                                   item: variation,
                                   title: variation.parentProductName,
                                   subtitle: variation.name.isEmpty ? nil : variation.name,
                                   quantity: quantity)
        case .variableParentProduct, .coupon:
            return nil
        }
    }

    mutating func addLoadingItem() -> Cart.PurchasableItem {
        let id = UUID()
        let loadingItem = PurchasableItem.loading(id: id)
        purchasableItems.insert(loadingItem, at: purchasableItems.startIndex)
        latestScannedItemID = id
        return loadingItem
    }

    @discardableResult
    mutating func updateLoadingItem(id: UUID, with posItem: POSItem) -> Cart.PurchasableItem? {
        guard let index = purchasableItems.firstIndex(where: { $0.id == id }) else { return nil }

        if let productItem = createPurchasableItem(from: posItem, id: id) {
            purchasableItems[index] = productItem
            return productItem
        } else {
            purchasableItems.remove(at: index)
            return nil
        }
    }

    mutating func removeItem(id: UUID) {
        purchasableItems.removeAll(where: { $0.id == id })
    }

    mutating func upsertCustomAmount(_ customAmount: POSCustomAmount) {
        if let index = customAmounts.firstIndex(where: { $0.id == customAmount.id }) {
            customAmounts[index] = customAmount
        } else {
            customAmounts.insert(customAmount, at: customAmounts.startIndex)
        }
    }

    mutating func removeCustomAmount(id: UUID) {
        customAmounts.removeAll(where: { $0.id == id })
    }

    var isEmpty: Bool {
        purchasableItems.isEmpty && coupons.isEmpty && customAmounts.isEmpty
    }

    var isNotEmpty: Bool {
        return !isEmpty
    }

    var hasOnlyCustomAmounts: Bool {
        let hasLoadedProduct = purchasableItems.contains {
            if case .loaded = $0.state { return true }
            return false
        }
        return customAmounts.isNotEmpty && !hasLoadedProduct
    }

    /// WooCommerce counts a coupon use as soon as the draft order is created, even when the
    /// discount is zero, so a coupon that cannot discount anything in the cart is not sent.
    func shouldSendCoupon(_ coupon: CouponItem) -> Bool {
        !hasOnlyCustomAmounts || coupon.mayDiscountCustomAmounts
    }

    /// Total number of entries in the cart across all entry types
    /// (purchasable items, coupons, and custom amounts).
    var totalItemCount: Int {
        purchasableItems.count + coupons.count + customAmounts.count
    }
}
