import Synchronization
@testable import NetworkingCore

/// MockStoreConnectionErrorRecorder: remembers what the networking layer reports about stores.
///
final class MockStoreConnectionErrorRecorder: StoreConnectionErrorRecording {
    private struct Recorded {
        var invalidSignatureSiteIDs: [Int64] = []
        var rejections: [StoreConnectionError] = []
        var successfulConnectionSiteIDs: [Int64] = []
    }

    private let recorded = Mutex(Recorded())

    var invalidSignatureSiteIDs: [Int64] { recorded.withLock { $0.invalidSignatureSiteIDs } }
    var rejections: [StoreConnectionError] { recorded.withLock { $0.rejections } }
    var successfulConnectionSiteIDs: [Int64] { recorded.withLock { $0.successfulConnectionSiteIDs } }

    func recordInvalidSignature(siteID: Int64) {
        recorded.withLock { $0.invalidSignatureSiteIDs.append(siteID) }
    }

    func recordApplicationPasswordRejection(_ rejection: ApplicationPasswordRejection, siteID: Int64) {
        recorded.withLock { $0.rejections.append(.init(siteID: siteID, reason: .applicationPasswordRejected(rejection))) }
    }

    func recordSuccessfulConnection(siteID: Int64) {
        recorded.withLock { $0.successfulConnectionSiteIDs.append(siteID) }
    }
}
