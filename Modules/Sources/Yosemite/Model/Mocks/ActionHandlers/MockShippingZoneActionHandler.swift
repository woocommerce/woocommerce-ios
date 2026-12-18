import Foundation
import Storage

struct MockShippingZoneActionHandler: MockActionHandler {

    typealias ActionType = ShippingZoneAction

    let objectGraph: MockObjectGraph
    let storageManager: StorageManagerType

    func handle(action: ActionType) {
        switch action {
        case .synchronizeShippingZones(_, let completion):
            completion(.success(()))
        }
    }
}
