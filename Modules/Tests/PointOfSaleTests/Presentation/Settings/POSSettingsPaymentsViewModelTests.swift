import Foundation
import Testing
@testable import PointOfSale

@MainActor
struct POSSettingsPaymentsViewModelTests {
    private let paymentSettings = MockPOSPaymentSettingsService()
    private let analytics = MockPOSAnalytics()

    @Test(arguments: [true, false])
    func init_when_setting_is_stored_then_loads_current_value(isEnabled: Bool) {
        // Given
        paymentSettings.isPaymentSuccessSoundEnabled = isEnabled

        // When
        let sut = makeSUT()

        // Then
        #expect(sut.isPaymentSuccessSoundEnabled == isEnabled)
    }

    @Test(arguments: [true, false])
    func setPaymentSuccessSoundEnabled_when_value_changes_then_saves_it_and_tracks_new_value(isEnabled: Bool) throws {
        // Given
        paymentSettings.isPaymentSuccessSoundEnabled = !isEnabled
        let sut = makeSUT()

        // When
        sut.setPaymentSuccessSoundEnabled(isEnabled)

        // Then
        #expect(sut.isPaymentSuccessSoundEnabled == isEnabled)
        #expect(paymentSettings.setPaymentSuccessSoundEnabledValues == [isEnabled])
        let event = try #require(analytics.events.first)
        #expect(analytics.events.count == 1)
        #expect(event.eventName == "payment_success_sound_toggled")
        #expect(event.properties["enabled"] as? String == (isEnabled ? "true" : "false"))
    }

    @Test func setPaymentSuccessSoundEnabled_when_value_is_unchanged_then_does_not_save_or_track() {
        // Given
        paymentSettings.isPaymentSuccessSoundEnabled = true
        let sut = makeSUT()

        // When
        sut.setPaymentSuccessSoundEnabled(true)

        // Then
        #expect(paymentSettings.setPaymentSuccessSoundEnabledValues.isEmpty)
        #expect(analytics.events.isEmpty)
    }

    // MARK: - Payment methods

    @Test(arguments: [
        (POSPaymentMethodSetting.card, "card"),
        (.nonCard(.cash), "cash"),
        (.nonCard(.scanToPay), "scan_to_pay"),
        (.nonCard(.markAsPaid), "mark_as_paid")
    ])
    func test_setMethod_when_operator_is_admin_then_saves_and_tracks_without_approval(method: POSPaymentMethodSetting, trackedMethod: String) throws {
        // Given
        let sut = makeSUT()
        let handler = makeHandler(role: .admin)

        // When
        sut.setMethod(method, isEnabled: false, approvalHandler: handler)

        // Then
        #expect(handler.request == nil)
        #expect(!sut.methods.isEnabled(method))
        #expect(sut.methods.nonCardMethodOrder == [.cash, .scanToPay, .markAsPaid])
        #expect(paymentSettings.paymentMethodPreferencesBySite[siteID] == sut.methods)
        let event = try #require(analytics.events.first)
        #expect(analytics.events.count == 1)
        #expect(event.eventName == "payment_methods_changed")
        #expect(event.properties["action"] as? String == "disable")
        #expect(event.properties["method"] as? String == trackedMethod)
        #expect(event.properties["enabled_before"] as? String == "true")
        #expect(event.properties["enabled_after"] as? String == "false")
        #expect(event.properties["settings_order"] as? String == "cash,scan_to_pay,mark_as_paid")
    }

    @Test func test_setMethod_when_last_method_is_turned_off_then_saves_all_methods_off() {
        // Given
        let sut = makeSUT()
        let handler = makeHandler(role: .admin)

        // When
        for method in [POSPaymentMethodSetting.card, .nonCard(.cash), .nonCard(.scanToPay), .nonCard(.markAsPaid)] {
            sut.setMethod(method, isEnabled: false, approvalHandler: handler)
        }

        // Then
        let saved = paymentSettings.paymentMethodPreferences(for: siteID)
        #expect(!saved.isCardEnabled)
        #expect(saved.enabledNonCardMethods.isEmpty)
    }

    @Test func test_setMethod_when_cashier_is_approved_then_saves_one_change() async {
        // Given
        let sut = makeSUT()
        let handler = makeHandler(role: .cashier)
        sut.setMethod(.nonCard(.cash), isEnabled: false, approvalHandler: handler)
        #expect(handler.request?.capability == .manageStoreSettings)
        #expect(sut.methods.isEnabled(.nonCard(.cash)))

        // When
        #expect(await handler.submit(pin: "1234"))

        // Then
        #expect(!sut.methods.isEnabled(.nonCard(.cash)))
        sut.setMethod(.card, isEnabled: false, approvalHandler: handler)
        #expect(handler.request?.capability == .manageStoreSettings)
        #expect(sut.methods.isCardEnabled)
        handler.cancel()
    }

    @Test func test_setMethod_when_cashier_cancels_then_keeps_methods_and_does_not_track() {
        // Given
        let sut = makeSUT()
        let handler = makeHandler(role: .cashier)

        // When
        sut.setMethod(.card, isEnabled: false, approvalHandler: handler)
        handler.cancel()

        // Then
        #expect(sut.methods == POSPaymentMethodPreferences())
        #expect(paymentSettings.paymentMethodPreferencesBySite.isEmpty)
        #expect(analytics.events.isEmpty)
    }

    @Test func test_setMethod_when_session_ends_during_approval_then_keeps_methods() async {
        // Given
        let sut = makeSUT()
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.cashier.staff)
        session.onManagerApproval = { session.endSession() }
        let handler = POSManagerOverrideHandler(session: session)
        sut.setMethod(.card, isEnabled: false, approvalHandler: handler)

        // When
        _ = await handler.submit(pin: "1234")

        // Then
        #expect(sut.methods == POSPaymentMethodPreferences())
        #expect(analytics.events.isEmpty)
        handler.cancel()
    }

    @Test func test_setMethod_when_save_fails_then_shows_error_until_next_save() {
        // Given
        let sut = makeSUT()
        let handler = makeHandler(role: .admin)
        paymentSettings.paymentMethodPreferencesError = CocoaError(.fileWriteUnknown)

        // When
        sut.setMethod(.card, isEnabled: false, approvalHandler: handler)

        // Then
        #expect(sut.didFailToSaveMethods)
        #expect(sut.methods.isCardEnabled)
        #expect(analytics.events.isEmpty)
        paymentSettings.paymentMethodPreferencesError = nil
        sut.setMethod(.card, isEnabled: false, approvalHandler: handler)
        #expect(!sut.didFailToSaveMethods)
        #expect(!sut.methods.isCardEnabled)
    }

    // MARK: - Reordering

    @Test func test_moveMethod_when_method_is_off_then_moves_it_and_keeps_it_off() throws {
        // Given
        paymentSettings.paymentMethodPreferencesBySite[siteID] = POSPaymentMethodPreferences(disabledNonCardMethods: [.scanToPay])
        let sut = makeSUT()

        // When
        sut.moveMethod(.scanToPay, to: 0, approvalHandler: makeHandler(role: .admin))

        // Then
        #expect(sut.methods.nonCardMethodOrder == [.scanToPay, .cash, .markAsPaid])
        #expect(sut.methods.enabledNonCardMethods == [.cash, .markAsPaid])
        let event = try #require(analytics.events.first)
        #expect(event.properties["action"] as? String == "reorder")
        #expect(event.properties["method"] as? String == "scan_to_pay")
        #expect(event.properties["enabled_after"] as? String == "false")
        #expect(event.properties["settings_order"] as? String == "scan_to_pay,cash,mark_as_paid")
    }

    @Test func test_moveMethod_when_position_is_unchanged_then_does_not_ask_for_approval() {
        // Given
        let sut = makeSUT()
        let handler = makeHandler(role: .cashier)

        // When
        sut.moveMethod(.cash, to: 0, approvalHandler: handler)

        // Then
        #expect(handler.request == nil)
        #expect(analytics.events.isEmpty)
    }

    @Test func test_moveMethod_when_operator_is_cashier_then_waits_for_approval() async {
        // Given
        let sut = makeSUT()
        let handler = makeHandler(role: .cashier)

        // When
        sut.moveMethod(.markAsPaid, to: 0, approvalHandler: handler)
        let orderBeforeApproval = sut.methods.nonCardMethodOrder
        #expect(await handler.submit(pin: "1234"))

        // Then
        #expect(orderBeforeApproval == [.cash, .scanToPay, .markAsPaid])
        #expect(sut.methods.nonCardMethodOrder == [.markAsPaid, .cash, .scanToPay])
    }

    @Test(arguments: [(0, 0, 0), (0, 59, 0), (0, 61, 1), (0, 171, 2), (0, 900, 2), (2, -61, 1), (2, -900, 0), (1, -30, 1)])
    func test_targetIndex_when_row_is_dragged_then_moves_past_the_middle_of_neighbors(source: Int, translation: Int, expected: Int) {
        // Given / When
        let target = POSReorderCalculator.targetIndex(from: source, translation: CGFloat(translation), rowHeights: [100, 100, 100], spacing: 10)

        // Then
        #expect(target == expected)
    }

    private let siteID: Int64 = 123

    private func makeSUT() -> POSSettingsPaymentsViewModel {
        POSSettingsPaymentsViewModel(paymentSettings: paymentSettings,
                                     methodPreferences: POSPaymentMethodPreferencesModel(siteID: siteID, paymentSettings: paymentSettings),
                                     analytics: analytics)
    }

    private func makeHandler(role: POSLocalRole) -> POSManagerOverrideHandler {
        POSManagerOverrideHandler(session: MockPOSAccessSession(currentStaff: role.staff))
    }
}
