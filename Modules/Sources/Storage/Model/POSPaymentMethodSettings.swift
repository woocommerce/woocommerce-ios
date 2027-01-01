import Foundation

/// The POS payment method choices saved for one store.
///
/// Methods are plain strings so that a value this app version does not know cannot fail the decoding of all app settings.
public struct POSPaymentMethodSettings: Codable, Equatable, Sendable {
    public let isCardEnabled: Bool
    public let methodOrder: [String]
    public let disabledMethods: [String]

    public init(isCardEnabled: Bool, methodOrder: [String], disabledMethods: [String]) {
        self.isCardEnabled = isCardEnabled
        self.methodOrder = methodOrder
        self.disabledMethods = disabledMethods
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isCardEnabled = try container.decodeIfPresent(Bool.self, forKey: .isCardEnabled) ?? true
        methodOrder = try container.decodeIfPresent([String].self, forKey: .methodOrder) ?? []
        disabledMethods = try container.decodeIfPresent([String].self, forKey: .disabledMethods) ?? []
    }
}
