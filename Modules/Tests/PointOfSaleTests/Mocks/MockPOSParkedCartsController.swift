import Foundation
@testable import PointOfSale
import struct Yosemite.Order
import struct Yosemite.POSParkedCart

@MainActor
final class MockPOSParkedCartsController: POSParkedCartsControllerProtocol {
    var listState: POSParkedCartsListState = .idle
    var parkedCount: Int?
    var isParking = false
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

    var prepareResumeResult: Result<POSResumedCart, POSParkedCartsError> = .success(POSResumedCart(cart: Cart(), missingCouponCodes: []))
    private(set) var prepareResumeCallCount = 0
    private(set) var spyPreparedParkedCart: POSParkedCart?
    func prepareResume(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) -> POSResumedCart {
        prepareResumeCallCount += 1
        spyPreparedParkedCart = parkedCart
        return try prepareResumeResult.get()
    }

    var finishResumeError: POSParkedCartsError?
    private(set) var spyFinishedParkedCarts: [POSParkedCart] = []
    func finishResume(_ parkedCart: POSParkedCart) async throws(POSParkedCartsError) {
        spyFinishedParkedCarts.append(parkedCart)
        if let finishResumeError {
            throw finishResumeError
        }
    }

    var thumbnailImageSourcesToReturn: [Int64: [String?]] = [:]
    private(set) var thumbnailImageSourcesCallCount = 0
    func thumbnailImageSources(for parkedCarts: [POSParkedCart]) async -> [Int64: [String?]] {
        thumbnailImageSourcesCallCount += 1
        return thumbnailImageSourcesToReturn
    }
}
