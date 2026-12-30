import CocoaLumberjackSwift
import Foundation
import Observation
import struct WooFoundation.WooAnalyticsEvent

@MainActor
@Observable
final class POSSettingsPaymentsViewModel {
    private(set) var isPaymentSuccessSoundEnabled: Bool
    private(set) var didFailToSaveMethods = false

    var methods: POSPaymentMethodPreferences { methodPreferences.preferences }

    @ObservationIgnored private let paymentSettings: POSPaymentSettingsServiceProtocol
    private let methodPreferences: POSPaymentMethodPreferencesModel
    @ObservationIgnored private let analytics: POSAnalyticsProviding

    init(paymentSettings: POSPaymentSettingsServiceProtocol = POSPaymentSettingsService(),
         methodPreferences: POSPaymentMethodPreferencesModel,
         analytics: POSAnalyticsProviding) {
        self.paymentSettings = paymentSettings
        self.methodPreferences = methodPreferences
        self.analytics = analytics
        self.isPaymentSuccessSoundEnabled = paymentSettings.isPaymentSuccessSoundEnabled
    }

    func setPaymentSuccessSoundEnabled(_ isEnabled: Bool) {
        guard isEnabled != isPaymentSuccessSoundEnabled else { return }
        paymentSettings.setPaymentSuccessSoundEnabled(isEnabled)
        isPaymentSuccessSoundEnabled = isEnabled
        analytics.track(event: .PointOfSale.paymentSuccessSoundToggled(isEnabled: isEnabled))
    }

    func setMethod(_ method: POSPaymentMethodSetting, isEnabled: Bool, approvalHandler: POSManagerOverrideHandler) {
        change(method, action: isEnabled ? .enable : .disable, approvalHandler: approvalHandler) {
            $0.setting(method, isEnabled: isEnabled)
        }
    }

    func moveMethod(_ method: POSNonCardPaymentMethod, to index: Int, approvalHandler: POSManagerOverrideHandler) {
        change(.nonCard(method), action: .reorder, approvalHandler: approvalHandler) {
            $0.moving(method, to: index)
        }
    }
}

private extension POSSettingsPaymentsViewModel {
    func change(_ method: POSPaymentMethodSetting,
                action: WooAnalyticsEvent.PointOfSale.PaymentMethodsChange,
                approvalHandler: POSManagerOverrideHandler,
                transform: @escaping (POSPaymentMethodPreferences) -> POSPaymentMethodPreferences) {
        guard transform(methods) != methods else { return }
        approvalHandler.gate(.manageStoreSettings, reason: Localization.approvalReason) { _ in
            let previous = self.methods
            let updated = transform(previous)
            do {
                try self.methodPreferences.save(updated)
            } catch {
                DDLogError("⛔️ POSSettingsPayments: failed to save payment methods: \(error)")
                self.didFailToSaveMethods = true
                return
            }
            self.didFailToSaveMethods = false
            self.analytics.track(event: .PointOfSale.paymentMethodsChanged(action: action,
                                                                           method: method,
                                                                           from: previous,
                                                                           to: updated))
        }
    }

    enum Localization {
        static let approvalReason = NSLocalizedString(
            "posSettingsPaymentsViewModel.paymentMethods.approvalReason",
            value: "Changing payment methods requires approval",
            comment: "Message in the PIN approval prompt when a cashier changes the accepted payment methods in Point of Sale settings."
        )
    }
}
