import Foundation

/// Remembers that the merchant closed the compatible printers notice on this device.
/// Logout is owned by the app target, which must clear it so the next merchant sees the notice.
public struct POSCompatiblePrintersNoticePreferences {
    private static let dismissedKey = "com.woocommerce.pos.compatiblePrintersNotice.dismissed"

    private let userDefaults: UserDefaults

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    var isDismissed: Bool {
        userDefaults.bool(forKey: Self.dismissedKey)
    }

    func markDismissed() {
        userDefaults.set(true, forKey: Self.dismissedKey)
    }

    public func clear() {
        userDefaults.removeObject(forKey: Self.dismissedKey)
    }
}
