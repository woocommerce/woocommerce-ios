import CocoaLumberjackSwift
import Foundation
import Observation
import struct Yosemite.Order
import struct Yosemite.POSCart
import struct Yosemite.POSCoupon
import enum Yosemite.POSItem
import struct Yosemite.POSParkedCart
import struct Yosemite.POSParkedCartSnapshot
import enum Yosemite.POSParkedCartServiceError
import protocol Yosemite.POSCatalogItemResolving
import protocol Yosemite.POSOrderServiceProtocol
import protocol Yosemite.PointOfSaleCouponServiceProtocol
import protocol Yosemite.PointOfSaleCouponFetchStrategyFactoryProtocol

enum POSParkedCartsListState: Equatable {
    case idle
    case loading
    case loaded([POSParkedCart])
    case error
}

enum POSParkedCartsError: Error, Equatable {
    case parkFailed
    case deleteFailed
    case alreadyResumed
    case unsupportedSnapshot
    case resumeFailed
}

struct POSResumedCart {
    let cart: Cart
    let missingCouponCodes: [String]
}

@MainActor
protocol POSParkedCartsControllerProtocol: AnyObject {
    var listState: POSParkedCartsListState { get }
    /// nil until the list has loaded once.
    var parkedCount: Int? { get }
    var isParking: Bool { get }
    /// Carts whose order is being deleted, by a delete or after a resume. They stay in the list until the store confirms the delete.
    var deletingCartIDs: Set<Int64> { get }
    func park(cart: Cart, name: String?, heldOrder: Order?) async throws(POSParkedCartsError)
    func loadParkedCarts() async
    /// Returns false when this call deleted nothing: the order was already gone or no longer parked, or another delete of it is in progress.
    @discardableResult
    func delete(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) -> Bool
    /// Builds the cart from the saved snapshot and the local catalog and coupons, without a network call, so it can show at once.
    func prepareResume(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) -> POSResumedCart
    /// Deletes a resumed cart's order, after its cart is showing, so the cart can't be resumed again.
    func finishResume(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError)
    /// Up to four image sources per parked cart ID, from the local catalog: product images first, in cart order,
    /// then nil placeholders for the cart's other products. Carts without products are left out.
    func thumbnailImageSources(for parkedCarts: [POSParkedCart]) async -> [Int64: [String?]]
}

@MainActor
@Observable final class POSParkedCartsController: POSParkedCartsControllerProtocol {
    private(set) var listState: POSParkedCartsListState = .idle
    private(set) var parkedCount: Int?
    private(set) var isParking = false
    private(set) var deletingCartIDs: Set<Int64> = []

    @ObservationIgnored private let orderService: POSOrderServiceProtocol
    @ObservationIgnored private let itemResolver: POSCatalogItemResolving
    @ObservationIgnored private let couponService: PointOfSaleCouponServiceProtocol
    @ObservationIgnored private let couponFetchStrategyFactory: PointOfSaleCouponFetchStrategyFactoryProtocol
    @ObservationIgnored private let currencySettingsProvider: POSCurrencySettingsProviding
    @ObservationIgnored private let now: () -> Date

    init(orderService: POSOrderServiceProtocol,
         itemResolver: POSCatalogItemResolving,
         couponService: PointOfSaleCouponServiceProtocol,
         couponFetchStrategyFactory: PointOfSaleCouponFetchStrategyFactoryProtocol,
         currencySettingsProvider: POSCurrencySettingsProviding,
         now: @escaping () -> Date = Date.init) {
        self.orderService = orderService
        self.itemResolver = itemResolver
        self.couponService = couponService
        self.couponFetchStrategyFactory = couponFetchStrategyFactory
        self.currencySettingsProvider = currencySettingsProvider
        self.now = now
    }

    func park(cart: Cart, name: String?, heldOrder: Order?) async throws(POSParkedCartsError) {
        // A double tap must not create two parked orders.
        guard !isParking else {
            throw .parkFailed
        }
        isParking = true
        defer { isParking = false }

        // The in-memory held order can be stale: the customer may have paid the Scan to Pay link after the cashier left that screen.
        var shouldTrashHeldOrder = false
        if let heldOrder, heldOrder.status == .pending {
            do {
                let currentHeldOrder = try await orderService.loadOrder(orderID: heldOrder.orderID)
                switch currentHeldOrder.status {
                case .processing, .completed, .onHold:
                    DDLogError("⛔️ [ParkedCarts] Held order \(heldOrder.orderID) was paid, not parking the cart")
                    throw POSParkedCartsError.parkFailed
                case .pending:
                    shouldTrashHeldOrder = true
                default:
                    break
                }
            } catch let error as POSParkedCartsError {
                throw error
            } catch {
                DDLogWarn("⚠️ [ParkedCarts] Could not re-check held order \(heldOrder.orderID), parking without trashing it: \(error)")
            }
        }

        let parkedCart: POSParkedCart
        do {
            // Always a new order: the held order may be `pending` with a live Scan to Pay link,
            // so parking it could let the customer pay the old link and checkout charge again.
            parkedCart = try await orderService.parkCart(POSCart(cart: cart),
                                                         currency: currencySettingsProvider.currencySettings.currencyCode,
                                                         name: name,
                                                         parkedAt: now(),
                                                         snapshot: cart.parkedSnapshot)
        } catch {
            DDLogError("⛔️ [ParkedCarts] Failed to park cart: \(error)")
            throw .parkFailed
        }

        if let heldOrder, shouldTrashHeldOrder {
            // Trashing ends the held order's payment link and gives back its coupon uses.
            do {
                try await orderService.trashOrder(orderID: heldOrder.orderID)
            } catch {
                DDLogWarn("⚠️ [ParkedCarts] Cart parked but failed to trash held pending order \(heldOrder.orderID): \(error)")
            }
        }

        if case .loaded(let carts) = listState {
            setLoaded([parkedCart] + carts)
        }
    }

    func loadParkedCarts() async {
        listState = .loading
        do {
            setLoaded(try await orderService.loadParkedCarts())
        } catch {
            DDLogError("⛔️ [ParkedCarts] Failed to load parked carts: \(error)")
            listState = .error
        }
    }

    @discardableResult
    func delete(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) -> Bool {
        // A second delete would fail once the first one removes the order.
        guard deletingCartIDs.insert(parkedCart.id).inserted else {
            return false
        }
        defer { deletingCartIDs.remove(parkedCart.id) }

        do {
            // The order may already be gone or no longer parked (e.g. resumed on another device); only a parked cart's order is deleted.
            guard try await orderService.loadParkedCart(orderID: parkedCart.id) != nil else {
                removeFromList(parkedCart.id)
                return false
            }
            try await orderService.deleteOrder(orderID: parkedCart.id)
        } catch POSParkedCartServiceError.orderNotFound {
            // Deleted elsewhere between the check and the delete.
            removeFromList(parkedCart.id)
            return false
        } catch {
            DDLogError("⛔️ [ParkedCarts] Failed to delete parked cart \(parkedCart.id): \(error)")
            throw .deleteFailed
        }
        removeFromList(parkedCart.id)
        return true
    }

    func prepareResume(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) -> POSResumedCart {
        // A cart whose order is being deleted is gone, or is already showing after an earlier resume.
        guard !deletingCartIDs.contains(parkedCart.id) else {
            throw .resumeFailed
        }
        guard case .success(let snapshot) = parkedCart.snapshot else {
            throw .unsupportedSnapshot
        }

        let catalogItems: [POSItem]
        do {
            catalogItems = try await itemResolver.items(productIDs: snapshot.productIDs, variationIDs: snapshot.variationIDs)
        } catch {
            DDLogError("⛔️ [ParkedCarts] Failed to resolve catalog items for parked cart \(parkedCart.id): \(error)")
            throw .resumeFailed
        }
        let availableCoupons = snapshot.hasCoupons ? await loadLocalCoupons() : []

        let result = Cart.fromParkedSnapshot(snapshot, catalogItems: catalogItems, availableCoupons: availableCoupons)
        return POSResumedCart(cart: result.cart, missingCouponCodes: result.missingCouponCodes)
    }

    func finishResume(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) {
        guard deletingCartIDs.insert(parkedCart.id).inserted else {
            throw .resumeFailed
        }
        defer { deletingCartIDs.remove(parkedCart.id) }

        // Read the order again: another device may have resumed the same cart.
        let currentParkedCart: POSParkedCart?
        do {
            currentParkedCart = try await orderService.loadParkedCart(orderID: parkedCart.id)
        } catch {
            DDLogError("⛔️ [ParkedCarts] Failed to check resumed parked cart \(parkedCart.id): \(error)")
            throw .resumeFailed
        }
        guard currentParkedCart != nil else {
            await loadParkedCarts()
            throw .alreadyResumed
        }

        do {
            try await orderService.deleteOrder(orderID: parkedCart.id)
        } catch POSParkedCartServiceError.orderNotFound {
            // Resumed or deleted elsewhere between the check and the delete.
            await loadParkedCarts()
            throw .alreadyResumed
        } catch {
            DDLogError("⛔️ [ParkedCarts] Failed to delete resumed parked cart \(parkedCart.id): \(error)")
            throw .resumeFailed
        }
        removeFromList(parkedCart.id)
    }
}

private extension POSParkedCartsController {
    func setLoaded(_ carts: [POSParkedCart]) {
        listState = .loaded(carts)
        parkedCount = carts.count
    }

    func removeFromList(_ orderID: Int64) {
        guard case .loaded(let carts) = listState else { return }
        setLoaded(carts.filter { $0.id != orderID })
    }

    /// Coupons that are off or fail to load count as not found, so the cashier is told which ones were left out.
    func loadLocalCoupons() async -> [POSCoupon] {
        do {
            let items = try await couponService.provideLocalPointOfSaleCoupons(fetchStrategy: couponFetchStrategyFactory.defaultStrategy)
            return items.compactMap { item in
                guard case .coupon(let coupon) = item else { return nil }
                return coupon
            }
        } catch {
            DDLogWarn("⚠️ [ParkedCarts] Failed to load local coupons for resume: \(error)")
            return []
        }
    }
}

extension POSParkedCartsController {
    func thumbnailImageSources(for parkedCarts: [POSParkedCart]) async -> [Int64: [String?]] {
        let productRows = parkedCarts.reduce(into: [Int64: [POSParkedCartSnapshot.Row]]()) { productRows, parkedCart in
            guard case .success(let snapshot) = parkedCart.snapshot else { return }
            let rows = snapshot.rows.filter { $0.isPurchasable }
            guard rows.isNotEmpty else { return }
            productRows[parkedCart.id] = rows
        }
        guard !productRows.isEmpty else { return [:] }

        var productIDs = Set<Int64>()
        var variationIDs = Set<Int64>()
        for row in productRows.values.joined() {
            switch row {
            case let .product(productID, _, _):
                productIDs.insert(productID)
            case let .variation(productID, variationID, _, _):
                // The parent is fetched too, for its image when the variation has none.
                productIDs.insert(productID)
                variationIDs.insert(variationID)
            case .coupon, .customAmount:
                break
            }
        }

        let items: [POSItem]
        do {
            items = try await itemResolver.items(productIDs: productIDs, variationIDs: variationIDs)
        } catch {
            DDLogError("⛔️ [ParkedCarts] Failed to resolve catalog items for parked cart thumbnails: \(error)")
            return [:]
        }

        var productImages: [Int64: String] = [:]
        var variationImages: [Int64: String] = [:]
        for item in items {
            switch item {
            case .simpleProduct(let product):
                productImages[product.productID] = product.productImageSource
            case .variableParentProduct(let product):
                productImages[product.productID] = product.productImageSource
            case .variation(let variation), .searchResultVariation(let variation, _):
                variationImages[variation.productVariationID] = variation.productImageSource
            case .coupon:
                break
            }
        }

        return productRows.mapValues { rows in
            var images: [String] = []
            for row in rows {
                let image: String?
                switch row {
                case let .product(productID, _, _):
                    image = productImages[productID]
                case let .variation(productID, variationID, _, _):
                    image = variationImages[variationID] ?? productImages[productID]
                case .coupon, .customAmount:
                    image = nil
                }
                if let image, !images.contains(image) {
                    images.append(image)
                }
            }
            let tileCount = min(rows.count, Constants.maximumThumbnailCount)
            let shownImages: [String?] = Array(images.prefix(tileCount))
            return shownImages + Array(repeating: nil, count: tileCount - shownImages.count)
        }
    }
}

private extension POSParkedCartSnapshot {
    var productIDs: Set<Int64> {
        Set(rows.compactMap { row in
            guard case let .product(productID, _, _) = row else { return nil }
            return productID
        })
    }

    var variationIDs: Set<Int64> {
        Set(rows.compactMap { row in
            guard case let .variation(_, variationID, _, _) = row else { return nil }
            return variationID
        })
    }

    var hasCoupons: Bool {
        rows.contains { row in
            guard case .coupon = row else { return false }
            return true
        }
    }
}

private extension POSParkedCartSnapshot.Row {
    var isPurchasable: Bool {
        switch self {
        case .product, .variation:
            return true
        case .coupon, .customAmount:
            return false
        }
    }
}

private enum Constants {
    static let maximumThumbnailCount = 4
}
