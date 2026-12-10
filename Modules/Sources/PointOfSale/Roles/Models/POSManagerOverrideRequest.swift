import Foundation

struct POSManagerOverrideRequest: Equatable, Identifiable {
    /// Unique per presentation so item-based modals refresh even when the same approval is requested again.
    let id = UUID()
    let capability: POSCapability
    let reason: String
    /// The requesting operator and access mode when the request opened, kept for its analytics events.
    let requester: POSStaff?
    let accessControlMode: String?

    init(capability: POSCapability, reason: String, requester: POSStaff? = nil, accessControlMode: String? = nil) {
        self.capability = capability
        self.reason = reason
        self.requester = requester
        self.accessControlMode = accessControlMode
    }
}
