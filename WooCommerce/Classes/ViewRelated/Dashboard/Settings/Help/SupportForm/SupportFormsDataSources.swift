import CryptoKit
import Foundation

/// Provides Mobile App Zendesk metadata.
///
struct MobileAppSupportDataSource: SupportFormMetaDataSource {
    let metadataProvider: SupportFormMetadataProvider

    var formID: Int64 {
        ZendeskForms.IDs.mobileForm
    }

    @MainActor var tags: [String] {
        metadataProvider.systemTags() + [ZendeskForms.Tags.wcMobileApps, ZendeskForms.Tags.jetpack]
    }

    @MainActor var customFields: [Int64: String] {
        var generalFields = metadataProvider.systemFields()
        generalFields[ZendeskForms.IDs.subCategory] = ZendeskForms.Fields.wooMobileApps
        return generalFields
    }
}

/// Provides IPP Zendesk metadata.
///
struct IPPSupportDataSource: SupportFormMetaDataSource {
    let metadataProvider: SupportFormMetadataProvider

    var formID: Int64 {
        ZendeskForms.IDs.mobileForm
    }

    @MainActor var tags: [String] {
        metadataProvider.systemTags() + [ZendeskForms.Tags.wcMobileApps, ZendeskForms.Tags.productAreaIPP, ZendeskForms.Tags.wcPayments]
    }

    @MainActor var customFields: [Int64: String] {
        var generalFields = metadataProvider.systemFields()
        generalFields[ZendeskForms.IDs.subCategory] = ZendeskForms.Fields.wooMobileApps
        return generalFields
    }
}

/// Provides WC Plugins Zendesk metadata.
///
struct WCPluginsSupportDataSource: SupportFormMetaDataSource {
    let metadataProvider: SupportFormMetadataProvider

    var formID: Int64 {
        ZendeskForms.IDs.wooForm
    }

    @MainActor var tags: [String] {
        metadataProvider.systemTags() + [ZendeskForms.Tags.wcCore, ZendeskForms.Tags.appTransfer, ZendeskForms.Tags.support]
    }

    @MainActor var customFields: [Int64: String] {
        var generalFields = metadataProvider.systemFields()
        generalFields[ZendeskForms.IDs.category] = ZendeskForms.Fields.support
        return generalFields
    }
}

/// Provides WC Payments Zendesk metadata.
///
struct WCPaySupportDataSource: SupportFormMetaDataSource {
    let metadataProvider: SupportFormMetadataProvider

    var formID: Int64 {
        ZendeskForms.IDs.wooForm
    }

    @MainActor var tags: [String] {
        metadataProvider.systemTags() + [ZendeskForms.Tags.appTransfer,
                                         ZendeskForms.Tags.wcPayments,
                                         ZendeskForms.Tags.payment,
                                         ZendeskForms.Tags.support,
                                         ZendeskForms.Tags.productAreaWCPayments]
    }

    @MainActor var customFields: [Int64: String] {
        var generalFields = metadataProvider.systemFields()
        generalFields[ZendeskForms.IDs.category] = ZendeskForms.Fields.support
        generalFields[ZendeskForms.IDs.subCategory] = ZendeskForms.Fields.payment
        return generalFields
    }
}

/// Provides Other Plugins Zendesk metadata.
///
struct OtherPluginsSupportDataSource: SupportFormMetaDataSource {
    let metadataProvider: SupportFormMetadataProvider

    var formID: Int64 {
        ZendeskForms.IDs.wooForm
    }

    @MainActor var tags: [String] {
        metadataProvider.systemTags() + [ZendeskForms.Tags.productAreaWooExtensions,
                                         ZendeskForms.Tags.appTransfer,
                                         ZendeskForms.Tags.support,
                                         ZendeskForms.Tags.store]
    }

    @MainActor var customFields: [Int64: String] {
        var generalFields = metadataProvider.systemFields()
        generalFields[ZendeskForms.IDs.category] = ZendeskForms.Fields.support
        generalFields[ZendeskForms.IDs.subCategory] = ZendeskForms.Fields.store
        return generalFields
    }
}

extension SupportFormMetaDataSource {
    /// Adds site address and optional AI chat context to the datasource metadata.
    ///
    @MainActor func customFields(siteAddress: String, handoff: SupportChatHandoff? = nil) -> [Int64: String] {
        var fields = customFields
        fields[ZendeskForms.IDs.siteAddress] = siteAddress
        handoff?.addFields(to: &fields)
        return fields
    }
}

/// Zendesk custom field IDs shared with support form tests.
///
enum ZendeskCustomFieldIDs {
    // Must be included at ticket creation for the transcript-linking webhook to run.
    // Zendesk's Support SDK requires this field to be visible and editable by end users.
    static let aiChatID: Int64 = 33538949515668
    // Keep disabled until the shared Zendesk text field is available on both ticket forms.
    static let handoffProof: Int64 = 0
}

struct SupportChatHandoff {
    let chatID: Int64
    private let key: SymmetricKey?
    private let proofFieldID: Int64
    private let now: () -> Date

    init?(chatID: Int64?,
          sessionID: String?,
          proofFieldID: Int64 = ZendeskCustomFieldIDs.handoffProof,
          now: @escaping () -> Date = Date.init) {
        guard let chatID, chatID > 0 else { return nil }
        self.chatID = chatID
        self.proofFieldID = proofFieldID
        self.now = now

        // Validate UUIDv4 and its RFC variant without normalizing the server's original bytes.
        if let sessionID, let uuid = UUID(uuidString: sessionID), uuid.uuid.6 >> 4 == 4, uuid.uuid.8 >> 6 == 2 {
            key = SymmetricKey(data: Data(sessionID.utf8))
        } else {
            key = nil
        }
    }

    // Sign at submission so time spent editing the support form doesn't shorten the proof's lifetime.
    func addFields(to fields: inout [Int64: String]) {
        fields[ZendeskCustomFieldIDs.aiChatID] = String(chatID)
        guard proofFieldID > 0, fields[proofFieldID] == nil, let proof = proof(at: Int64(now().timeIntervalSince1970)) else { return }
        fields[proofFieldID] = proof
    }

    func proof(at timestamp: Int64) -> String? {
        guard let key else { return nil }
        let message = "woo-handoff:v1:\(chatID):\(timestamp)"
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
        let hex = mac.map { String(format: "%02x", $0) }.joined()
        return "v1.\(timestamp).\(hex)"
    }
}

/// Zendesk Constant Values
///
private enum ZendeskForms {
    /// Custom Field IDs
    ///
    enum IDs {
        static let mobileForm: Int64 = 360000010286
        static let wooForm: Int64 = 189946
        static let category: Int64 = 25176003
        static let subCategory: Int64 = 25176023
        static let siteAddress: Int64 = 22054927
    }

    /// Custom Field Values
    ///
    enum Fields {
        static let wooMobileApps = "WooCommerce Mobile Apps"
        static let support = "support"
        static let store = "store"
        static let payment = "payment"
    }

    /// Common Tags
    ///
    enum Tags {
        static let support = Fields.support
        static let store = Fields.store
        static let payment = Fields.payment
        static let jetpack = "jetpack"
        static let wcCore = "woocommerce_core"
        static let wcPayments = "woocommerce_payments"
        static let appTransfer = "mobile_app_woo_transfer"
        static let wcMobileApps = "woocommerce_mobile_apps"
        static let productAreaIPP = "product_area_apps_in_person_payments"
        static let productAreaWooExtensions = "product_area_woo_extensions"
        static let productAreaWCPayments = "product_area_woo_payment_gateway"
    }
}
