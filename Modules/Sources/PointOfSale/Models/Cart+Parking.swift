import Foundation
import enum Yosemite.POSItem
import struct Yosemite.POSCoupon
import struct Yosemite.POSCustomAmount
import struct Yosemite.POSParkedCartSnapshot
import struct Yosemite.POSSimpleProduct
import struct Yosemite.POSVariation

extension Cart {
    /// Loaded purchasable items, coupons and custom amounts, in cart order. Loading and error rows are left out.
    var parkedSnapshot: POSParkedCartSnapshot {
        let itemRows = purchasableItems.compactMap { item -> POSParkedCartSnapshot.Row? in
            guard case .loaded(let orderable) = item.state else { return nil }
            if let product = orderable as? POSSimpleProduct {
                return .product(productID: product.productID, name: item.title, quantity: item.quantity)
            } else if let variation = orderable as? POSVariation {
                return .variation(productID: variation.productID,
                                  variationID: variation.productVariationID,
                                  name: [item.title, item.subtitle].compactMap { $0 }.joined(separator: " - "),
                                  quantity: item.quantity)
            }
            return nil
        }
        let couponRows = coupons.map { POSParkedCartSnapshot.Row.coupon(code: $0.code) }
        let customAmountRows = customAmounts.map {
            POSParkedCartSnapshot.Row.customAmount(name: $0.name, amount: $0.amount, isTaxable: $0.isTaxable)
        }
        return POSParkedCartSnapshot(rows: itemRows + couponRows + customAmountRows)
    }

    /// Quantities of the loaded purchasable items plus the custom amounts: the same count the parked cart list shows.
    var parkedItemCount: Int {
        let loadedQuantity = purchasableItems.reduce(0) { total, item in
            if case .loaded = item.state { return total + item.quantity }
            return total
        }
        return loadedQuantity + customAmounts.count
    }

    /// A cart with only custom amounts can be parked. Coupons alone cannot.
    var hasLoadedItems: Bool {
        let hasLoadedPurchasableItem = purchasableItems.contains {
            if case .loaded = $0.state { return true }
            return false
        }
        return hasLoadedPurchasableItem || customAmounts.isNotEmpty
    }

    /// Rebuilds a cart. Products not in `catalogItems` become error rows titled with the saved name.
    /// Coupons not in `availableCoupons` (matched by code, case-insensitive) are left out and returned.
    static func fromParkedSnapshot(_ snapshot: POSParkedCartSnapshot,
                                   catalogItems: [POSItem],
                                   availableCoupons: [POSCoupon]) -> (cart: Cart, missingCouponCodes: [String]) {
        var cart = Cart()
        var missingCouponCodes: [String] = []

        // Rows are appended, not inserted at the front, so the saved newest-first order is kept.
        for row in snapshot.rows {
            switch row {
            case let .product(productID, name, quantity):
                let match = catalogItems.first { item in
                    if case .simpleProduct(let product) = item { return product.productID == productID }
                    return false
                }
                cart.purchasableItems.append(purchasableItem(for: match, savedName: name, quantity: quantity))
            case let .variation(_, variationID, name, quantity):
                let match = catalogItems.first { item in
                    switch item {
                    case .variation(let variation), .searchResultVariation(let variation, _):
                        return variation.productVariationID == variationID
                    default:
                        return false
                    }
                }
                cart.purchasableItems.append(purchasableItem(for: match, savedName: name, quantity: quantity))
            case .coupon(let code):
                if let coupon = availableCoupons.first(where: { $0.code.caseInsensitiveCompare(code) == .orderedSame }) {
                    cart.coupons.append(Cart.CouponItem(coupon))
                } else {
                    missingCouponCodes.append(code)
                }
            case let .customAmount(name, amount, isTaxable):
                cart.customAmounts.append(POSCustomAmount(name: name, amount: amount, isTaxable: isTaxable))
            }
        }
        return (cart, missingCouponCodes)
    }

    private static func purchasableItem(for match: POSItem?, savedName: String, quantity: Int) -> Cart.PurchasableItem {
        if let match, let item = Cart().createPurchasableItem(from: match, quantity: quantity) {
            return item
        }
        return Cart.PurchasableItem(id: UUID(),
                                    title: savedName,
                                    subtitle: Localization.itemUnavailable,
                                    quantity: quantity,
                                    state: .error)
    }
}

private extension Cart {
    enum Localization {
        static let itemUnavailable = NSLocalizedString(
            "pos.parkedCarts.resume.itemUnavailable",
            value: "No longer available",
            comment: "Subtitle of a POS cart row for an item from a parked cart that can no longer be found in the store catalog."
        )
    }
}
