import Foundation
@testable import PointOfSale
import struct Yosemite.Order
import struct Yosemite.POSParkedCart

@MainActor
final class MockPOSParkedCartsController: POSParkedCartsControllerProtocol {
    var listState: POSParkedCartsListState = .idle
    var parkedCount: Int?
    var isParking = false
    var isResuming = false
    var deletingCartIDs: Set<Int64> = []

    var parkError: POSParkedCartsError?
    private(set) var parkCallCount = 0
    private(set) var spyParkCart: Cart?
    private(set) var spyParkName: String?
    private(set) var spyParkHeldOrder: Order?

    func park(cart: Cart, name: String?, heldOrder: Order?) async throws(POSParkedCartsError) {
        parkCallCount += 1
        spyParkCart = cart
        spyParkName = name
        spyParkHeldOrder = heldOrder
        if let parkError {
            throw parkError
        }
    }

    private(set) var loadParkedCartsCallCount = 0
    func loadParkedCarts() async {
        loadParkedCartsCallCount += 1
    }

    var deleteError: POSParkedCartsError?
    private(set) var spyDeletedParkedCarts: [POSParkedCart] = []
    var deleteReturnValue = true
    func delete(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) -> Bool {
        spyDeletedParkedCarts.append(parkedCart)
        if let deleteError {
            throw deleteError
        }
        return deleteReturnValue
    }

    var resumeResult: Result<POSResumedCart, POSParkedCartsError> = .success(POSResumedCart(cart: Cart(), missingCouponCodes: []))
    private(set) var resumeCallCount = 0
    private(set) var spyResumedParkedCart: POSParkedCart?
    func resume(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) -> POSResumedCart {
        resumeCallCount += 1
        spyResumedParkedCart = parkedCart
        return try resumeResult.get()
    }

    var thumbnailImageSourcesToReturn: [Int64: [String?]] = [:]
    private(set) var thumbnailImageSourcesCallCount = 0
    func thumbnailImageSources(for parkedCarts: [POSParkedCart]) async -> [Int64: [String?]] {
        thumbnailImageSourcesCallCount += 1
        return thumbnailImageSourcesToReturn
    }
}
