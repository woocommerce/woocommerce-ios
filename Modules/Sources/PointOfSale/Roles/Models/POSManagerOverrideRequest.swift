import Foundation

struct POSManagerOverrideRequest: Equatable, Identifiable {
    /// Unique per presentation so item-based modals refresh even when the same approval is requested again.
    let id = UUID()
    let capability: POSCapability
    let title: String
    let reason: String
    /// The requesting operator and access mode when the request opened, kept for its analytics events.
    let requester: POSStaff?
    let accessControlMode: String?

    init(capability: POSCapability,
         title: String = Localization.approvalRequired,
         reason: String,
         requester: POSStaff? = nil,
         accessControlMode: String? = nil) {
        self.capability = capability
        self.title = title
        self.reason = reason
        self.requester = requester
        self.accessControlMode = accessControlMode
    }
}

extension POSManagerOverrideRequest {
    enum Localization {
        static let approvalRequired = NSLocalizedString(
            "pos.managerOverride.approvalRequired.title",
            value: "Approval required",
            comment: "Title shown on the POS manager approval modal."
        )
    }
}
