import Foundation
import enum Yosemite.POSItem
import protocol Yosemite.POSCatalogItemResolving

@MainActor
final class MockPOSCatalogItemResolver: POSCatalogItemResolving {
    var itemsToReturn: [POSItem] = []
    var errorToThrow: Error?
    var onItemsCalled: (@MainActor () async -> Void)?

    private(set) var itemsCallCount = 0
    private(set) var spyProductIDs: Set<Int64>?
    private(set) var spyVariationIDs: Set<Int64>?

    func items(productIDs: Set<Int64>, variationIDs: Set<Int64>) async throws -> [POSItem] {
        itemsCallCount += 1
        spyProductIDs = productIDs
        spyVariationIDs = variationIDs
        await onItemsCalled?()
        if let errorToThrow {
            throw errorToThrow
        }
        return itemsToReturn
    }
}
