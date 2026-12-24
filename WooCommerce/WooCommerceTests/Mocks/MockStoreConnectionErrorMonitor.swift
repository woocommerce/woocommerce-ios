import Combine
import Foundation
import Yosemite

/// MockStoreConnectionErrorMonitor: lets tests decide which store, if any, is unreachable.
///
/// Deliberately matches the real monitor on the two things a consumer can observe: changes are announced
/// on the main queue, and a value equal to the current one is not announced again.
///
final class MockStoreConnectionErrorMonitor: StoreConnectionErrorMonitoring {
    private let subject = CurrentValueSubject<StoreConnectionError?, Never>(nil)

    var connectionError: StoreConnectionError? {
        subject.value
    }

    var connectionErrorPublisher: AnyPublisher<StoreConnectionError?, Never> {
        subject.receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    /// Simulates the networking layer flagging or clearing a store.
    ///
    func simulateAffectedSiteID(_ siteID: Int64?) {
        guard affectedSiteID != siteID else {
            return
        }
        subject.send(siteID.map { StoreConnectionError(siteID: $0, reason: .invalidSignature) })
    }
}
