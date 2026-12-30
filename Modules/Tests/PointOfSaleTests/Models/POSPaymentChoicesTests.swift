import Testing
@testable import PointOfSale

struct POSPaymentChoicesTests {
    // MARK: - Checkout layouts

    @Test(arguments: [
        // Reader on
        LayoutCase(name: "Reader connected, three other methods", card: .connected, enabled: [.cash, .scanToPay, .markAsPaid],
                   prompt: .readerConnected, direct: [.cash], other: [.scanToPay, .markAsPaid]),
        LayoutCase(name: "Reader disconnected, three other methods", card: .disconnected, enabled: [.cash, .scanToPay, .markAsPaid],
                   prompt: .readerDisconnected, direct: [.cash], other: [.scanToPay, .markAsPaid]),
        LayoutCase(name: "Reader connected, no other methods", card: .connected, enabled: [], prompt: .readerConnected, direct: [], other: []),
        LayoutCase(name: "Reader disconnected, no other methods", card: .disconnected, enabled: [],
                   prompt: .readerDisconnected, direct: [], other: [], showsConnect: true),
        // Reader off
        LayoutCase(name: "Cards off, three methods", card: nil, enabled: [.cash, .scanToPay, .markAsPaid],
                   prompt: nil, direct: [.cash], other: [.scanToPay, .markAsPaid]),
        LayoutCase(name: "Cards off, Cash and Scan to Pay", card: nil, enabled: [.cash, .scanToPay],
                   prompt: nil, direct: [.cash, .scanToPay], other: []),
        LayoutCase(name: "Cards off, only Mark as paid", card: nil, enabled: [.markAsPaid], prompt: nil, direct: [.markAsPaid], other: []),
        LayoutCase(name: "Cards off, only Cash", card: nil, enabled: [.cash], prompt: nil, direct: [.cash], other: []),
        LayoutCase(name: "Cards off, only Scan to Pay", card: nil, enabled: [.scanToPay], prompt: nil, direct: [.scanToPay], other: []),
        // Custom order
        LayoutCase(name: "Cards off, Scan to Pay first", card: nil, enabled: [.scanToPay, .cash, .markAsPaid],
                   prompt: nil, direct: [.scanToPay], other: [.cash, .markAsPaid]),
        LayoutCase(name: "Reader connected, Mark as paid first", card: .connected, enabled: [.markAsPaid, .cash],
                   prompt: .readerConnected, direct: [.markAsPaid, .cash], other: [])
    ])
    fileprivate func test_init_when_methods_are_available_then_matches_checkout_layout(layout: LayoutCase) throws {
        // Given
        let disabled = Set(POSNonCardPaymentMethod.allCases).subtracting(layout.enabled)
        let preferences = POSPaymentMethodPreferences(isCardEnabled: layout.card != nil,
                                                      nonCardMethodOrder: layout.enabled,
                                                      disabledNonCardMethods: disabled)

        // When
        let choices = makeChoices(preferences: preferences, cardState: layout.card ?? .connected)

        // Then
        let options = try #require(choices.options)
        #expect(options.cardPrompt == layout.prompt)
        #expect(options.directMethods == layout.direct)
        #expect(options.otherMethods == layout.other)
        #expect(options.showsConnectReaderButton == layout.showsConnect)
        #expect(choices.allowsCardCollection == (layout.card != nil))
    }

    @Test(arguments: switchCombinations, methodOrders)
    fileprivate func test_init_when_switches_and_order_change_then_offers_only_enabled_methods_in_order(switches: Switches,
                                                                                                        order: [POSNonCardPaymentMethod]) {
        // Given
        let preferences = POSPaymentMethodPreferences(isCardEnabled: switches.isCardEnabled,
                                                      nonCardMethodOrder: order,
                                                      disabledNonCardMethods: switches.disabledMethods)

        // When
        let choices = makeChoices(preferences: preferences, cardState: .disconnected)

        // Then
        let enabledCount = POSNonCardPaymentMethod.allCases.count - switches.disabledMethods.count
        guard switches.isCardEnabled || enabledCount > 0 else {
            #expect(choices == .noMethodsAvailable)
            #expect(!choices.allowsCardCollection)
            return
        }
        let direct = choices.options?.directMethods ?? []
        let other = choices.options?.otherMethods ?? []
        #expect(direct + other == order.filter { !switches.disabledMethods.contains($0) })
        #expect(direct.count == [0, 1, 2, 1][enabledCount])
        #expect(choices.allowsCardCollection == switches.isCardEnabled)
    }

    // MARK: - Eligibility

    @Test
    func test_init_when_enabled_method_is_not_eligible_then_leaves_it_out() {
        // When
        let choices = makeChoices(eligibleNonCardMethods: [.cash, .markAsPaid])

        // Then
        #expect(choices.options?.directMethods == [.cash, .markAsPaid])
        #expect(choices.options?.otherMethods == [])
    }

    @Test
    func test_init_when_only_card_is_enabled_and_card_is_unsupported_then_no_methods_are_available() {
        // Given
        let preferences = POSPaymentMethodPreferences(disabledNonCardMethods: Set(POSNonCardPaymentMethod.allCases))

        // When
        let choices = makeChoices(preferences: preferences, cardState: .unsupported)

        // Then
        #expect(choices == .noMethodsAvailable)
    }

    // MARK: - Zero total

    @Test(arguments: switchCombinations)
    fileprivate func test_init_when_total_is_zero_then_completes_free_order_for_any_switches(switches: Switches) {
        // Given
        let preferences = POSPaymentMethodPreferences(isCardEnabled: switches.isCardEnabled,
                                                      disabledNonCardMethods: switches.disabledMethods)

        // When
        let choices = makeChoices(isZeroTotal: true, preferences: preferences)

        // Then
        #expect(choices == .completeFreeOrder)
        #expect(!choices.allowsCardCollection)
    }

    @Test func test_showsConnectReaderButton_when_checkout_is_the_only_place_to_connect_then_shows_it_next_to_other_methods() throws {
        // When
        let choices = POSPaymentChoices(isZeroTotal: false,
                                        preferences: .init(),
                                        eligibleNonCardMethods: Set(POSNonCardPaymentMethod.allCases),
                                        cardState: .disconnected,
                                        hasReaderControlOutsideCheckout: false)

        // Then
        let options = try #require(choices.options)
        #expect(options.showsConnectReaderButton)
        #expect(options.directMethods == [.cash])
    }

    // MARK: - Tap to Pay

    @Test
    func test_init_when_tap_to_pay_is_selected_and_sheet_is_shown_then_keeps_card_switch_in_sheet() throws {
        // When
        let options = try #require(makeChoices(cardState: .phone(selected: .tapToPay)).options)

        // Then
        #expect(options.cardPrompt == .tapToPay)
        #expect(options.alternateCardRail == .bluetoothReader)
        #expect(!options.showsCardSwitchAction)
    }

    @Test(arguments: [
        (POSCardPaymentRail.tapToPay, POSCardPaymentRail.bluetoothReader),
        (POSCardPaymentRail.bluetoothReader, POSCardPaymentRail.tapToPay)
    ])
    func test_init_when_both_card_options_are_supported_without_sheet_then_shows_card_switch_action(selected: POSCardPaymentRail,
                                                                                                   alternate: POSCardPaymentRail) throws {
        // Given
        let preferences = POSPaymentMethodPreferences(nonCardMethodOrder: [.scanToPay, .cash, .markAsPaid],
                                                      disabledNonCardMethods: [.markAsPaid])

        // When
        let options = try #require(makeChoices(preferences: preferences, cardState: .phone(selected: selected)).options)

        // Then
        #expect(options.directMethods == [.scanToPay, .cash])
        #expect(options.alternateCardRail == alternate)
        #expect(options.showsCardSwitchAction)
    }

    @Test
    func test_init_when_selected_card_option_is_unsupported_then_uses_supported_one() {
        // Given
        let cardState = POSCardCollectionState(supportedRails: [.bluetoothReader], selectedRail: .tapToPay, isReaderConnected: true)

        // When
        let choices = makeChoices(cardState: cardState)

        // Then
        #expect(choices.options?.cardPrompt == .readerConnected)
        #expect(choices.options?.alternateCardRail == nil)
    }

    @Test
    func test_init_when_cards_are_off_on_tap_to_pay_phone_then_hides_every_card_option() {
        // When
        let choices = makeChoices(preferences: POSPaymentMethodPreferences(isCardEnabled: false), cardState: .phone(selected: .tapToPay))

        // Then
        #expect(choices.options?.cardPrompt == nil)
        #expect(choices.options?.alternateCardRail == nil)
        #expect(!choices.allowsCardCollection)
    }

    // MARK: - Order on hold

    @Test(arguments: [
        (POSCardPaymentRail.bluetoothReader, true, POSPaymentOptions.CardPrompt.orderOnHold),
        (.bluetoothReader, false, .readerDisconnected),
        (.tapToPay, true, .tapToPay)
    ])
    func test_init_when_order_is_on_hold_then_changes_only_connected_reader_prompt(selected: POSCardPaymentRail,
                                                                                  isReaderConnected: Bool,
                                                                                  prompt: POSPaymentOptions.CardPrompt) {
        // Given
        let cardState = POSCardCollectionState(supportedRails: [.bluetoothReader, .tapToPay],
                                               selectedRail: selected,
                                               isReaderConnected: isReaderConnected,
                                               isOrderOnHold: true)

        // When
        let choices = makeChoices(cardState: cardState)

        // Then
        #expect(choices.options?.cardPrompt == prompt)
    }

    @Test
    func test_init_when_order_is_on_hold_and_cards_are_off_then_has_no_card_prompt() {
        // Given
        let cardState = POSCardCollectionState(supportedRails: [.bluetoothReader],
                                               selectedRail: .bluetoothReader,
                                               isReaderConnected: true,
                                               isOrderOnHold: true)

        // When
        let choices = makeChoices(preferences: .init(isCardEnabled: false), cardState: cardState)

        // Then
        #expect(choices.options?.cardPrompt == nil)
    }

    // MARK: - Preferences

    @Test
    func test_preferences_when_created_with_defaults_then_enables_every_method() {
        // When
        let preferences = POSPaymentMethodPreferences()

        // Then
        #expect(preferences.isCardEnabled)
        #expect(preferences.enabledNonCardMethods == [.cash, .scanToPay, .markAsPaid])
    }

    @Test
    func test_preferences_when_saved_order_has_missing_and_repeated_methods_then_lists_each_method_once() {
        // When
        let preferences = POSPaymentMethodPreferences(nonCardMethodOrder: [.markAsPaid, .markAsPaid])

        // Then
        #expect(preferences.nonCardMethodOrder == [.markAsPaid, .cash, .scanToPay])
    }

    @Test
    func test_preferences_when_disabled_method_moves_then_keeps_its_position_when_enabled_again() {
        // Given
        let order: [POSNonCardPaymentMethod] = [.scanToPay, .cash, .markAsPaid]

        // When
        let withCashOff = POSPaymentMethodPreferences(nonCardMethodOrder: order, disabledNonCardMethods: [.cash])
        let withCashOn = POSPaymentMethodPreferences(nonCardMethodOrder: withCashOff.nonCardMethodOrder)

        // Then
        #expect(withCashOff.enabledNonCardMethods == [.scanToPay, .markAsPaid])
        #expect(withCashOn.enabledNonCardMethods == order)
    }
}

private extension POSPaymentChoicesTests {
    func makeChoices(isZeroTotal: Bool = false,
                     preferences: POSPaymentMethodPreferences = POSPaymentMethodPreferences(),
                     eligibleNonCardMethods: Set<POSNonCardPaymentMethod> = Set(POSNonCardPaymentMethod.allCases),
                     cardState: POSCardCollectionState = .connected) -> POSPaymentChoices {
        POSPaymentChoices(isZeroTotal: isZeroTotal,
                          preferences: preferences,
                          eligibleNonCardMethods: eligibleNonCardMethods,
                          cardState: cardState)
    }
}

private struct LayoutCase: CustomTestStringConvertible {
    let name: String
    /// Nil when the merchant turned cards off.
    let card: POSCardCollectionState?
    let enabled: [POSNonCardPaymentMethod]
    let prompt: POSPaymentOptions.CardPrompt?
    let direct: [POSNonCardPaymentMethod]
    let other: [POSNonCardPaymentMethod]
    var showsConnect = false

    var testDescription: String { name }
}

private struct Switches {
    let isCardEnabled: Bool
    let disabledMethods: Set<POSNonCardPaymentMethod>
}

private let switchCombinations: [Switches] = [true, false].flatMap { isCardEnabled in
    let disabledSets: [Set<POSNonCardPaymentMethod>] = [
        [], [.cash], [.scanToPay], [.markAsPaid],
        [.cash, .scanToPay], [.cash, .markAsPaid], [.scanToPay, .markAsPaid],
        [.cash, .scanToPay, .markAsPaid]
    ]
    return disabledSets.map { Switches(isCardEnabled: isCardEnabled, disabledMethods: $0) }
}

private let methodOrders: [[POSNonCardPaymentMethod]] = [
    [.cash, .scanToPay, .markAsPaid],
    [.cash, .markAsPaid, .scanToPay],
    [.scanToPay, .cash, .markAsPaid],
    [.scanToPay, .markAsPaid, .cash],
    [.markAsPaid, .cash, .scanToPay],
    [.markAsPaid, .scanToPay, .cash]
]

private extension POSCardCollectionState {
    static let connected = POSCardCollectionState(supportedRails: [.bluetoothReader], selectedRail: .bluetoothReader, isReaderConnected: true)
    static let disconnected = POSCardCollectionState(supportedRails: [.bluetoothReader], selectedRail: .bluetoothReader, isReaderConnected: false)
    static let unsupported = POSCardCollectionState(supportedRails: [], selectedRail: .bluetoothReader, isReaderConnected: false)

    static func phone(selected: POSCardPaymentRail) -> POSCardCollectionState {
        POSCardCollectionState(supportedRails: [.tapToPay, .bluetoothReader], selectedRail: selected, isReaderConnected: true)
    }
}

private extension POSPaymentChoices {
    var options: POSPaymentOptions? {
        guard case .methods(let options) = self else {
            return nil
        }
        return options
    }
}
