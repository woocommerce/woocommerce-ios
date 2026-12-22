import Foundation

/// Protocol for `FeatureFlagsRemote` mainly used for mocking.
///
public protocol FeatureFlagRemoteProtocol: Sendable {
    /// Only for `FeatureFlagStore`. Delete it once every flag has moved to `FetchedFeatureFlagService`.
    func loadAllFeatureFlags() async throws -> [RemoteFeatureFlag: Bool]
    func loadFeatureFlagValues() async throws -> [String: Bool]
}

/// Feature Flags: Remote Endpoints
///
public class FeatureFlagRemote: Remote, FeatureFlagRemoteProtocol, @unchecked Sendable {
    private let userDefaults: UserDefaults

    public init(network: Network, userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        super.init(network: network)
    }

    public func loadAllFeatureFlags() async throws -> [RemoteFeatureFlag: Bool] {
        let valuesByFeatureFlagString = try await loadFeatureFlagValues()
        return Dictionary(uniqueKeysWithValues: valuesByFeatureFlagString.compactMap { key, value in
            guard let featureFlag = RemoteFeatureFlag(rawValue: key) else {
                return nil
            }
            return (featureFlag, value)
        })
    }

    /// Every flag the server sends, keyed by its server name.
    public func loadFeatureFlagValues() async throws -> [String: Bool] {
        let parameters: [String: String] = [
            ParameterKeys.platform: "ios",
            ParameterKeys.marketingVersion: Bundle.main.marketingVersion,
            ParameterKeys.deviceID: deviceID,
        ]

        let request = DotcomRequest(wordpressApiVersion: .wpcomMark2, method: .get, path: Paths.lookup, parameters: parameters)
        return try await enqueue(request)
    }

    /// Stable per-install identifier sent as `device_id` for rollout bucketing.
    private var deviceID: String {
        if let storedID = userDefaults.string(forKey: UserDefaultsKeys.deviceID) {
            return storedID
        }
        let newID = UUID().uuidString
        userDefaults.set(newID, forKey: UserDefaultsKeys.deviceID)
        return newID
    }
}

public enum RemoteFeatureFlag: CaseIterable, Hashable, Decodable, Sendable {
    case pointOfSale
    case posLocalCatalogM1
    case wooPosTabletPromoBanner
    case selfDrivenPushNotificationsM1
    case pointOfSaleScanToPay
    case wooAIAssistant
    case qrCodeLogin
    case analyticsCardsRedesign
    case orderShippingZoneMethods

    init?(rawValue: String) {
        switch rawValue {
        case "woo_pos":
            self = .pointOfSale
        case "woo_pos_local_catalog_m1":
            self = .posLocalCatalogM1
        case "woo_pos_tablet_promo_banner":
            self = .wooPosTabletPromoBanner
        case "woo_self_driven_push_notifications_m1":
            self = .selfDrivenPushNotificationsM1
        case "woo_pos_scan_to_pay":
            self = .pointOfSaleScanToPay
        case "woo_mobile_ai_assistant":
            self = .wooAIAssistant
        case "woo_qr_code_login":
            self = .qrCodeLogin
        case "woo_analytics_cards_redesign":
            self = .analyticsCardsRedesign
        case "woo_order_shipping_zone_methods":
            self = .orderShippingZoneMethods
        default:
            return nil
        }
    }
}

// MARK: - Constants!
//
private extension FeatureFlagRemote {
    enum Paths {
        static let lookup = "mobile/feature-flags"
    }

    enum ParameterKeys {
        static let platform = "platform"
        static let marketingVersion = "marketing_version"
        static let deviceID = "device_id"
    }

    enum UserDefaultsKeys {
        static let deviceID = "FeatureFlagDeviceID"
    }
}
