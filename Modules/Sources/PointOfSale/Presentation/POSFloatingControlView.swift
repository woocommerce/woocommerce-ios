import SwiftUI
import struct WooFoundation.WooAnalyticsEvent

struct POSFloatingControlView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posBackgroundAppearance) var backgroundAppearance
    @Environment(\.posFeatureFlags) private var featureFlags
    @Environment(\.posAccessSession) private var session
    @Environment(\.posAnalytics) private var analytics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(POSOrderListModel.self) private var orderListModel: POSOrderListModel?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Binding private var showSupport: Bool
    @Binding private var showDocumentation: Bool
    @Binding private var showSettings: Bool
    /// Invoked when the Exit POS menu item is tapped. The host gates it on `.exitPOS`.
    private let onExitSelected: () -> Void
    /// Invoked when the Orders menu item is tapped.
    private let onOrdersSelected: () -> Void
    /// Invoked when the Parked carts menu item is tapped.
    private let onParkedCartsSelected: () -> Void
    @State private var showProductRestrictionsModal: Bool = false
    @State private var showBarcodeScanningModal: Bool = false

    init(onExitSelected: @escaping () -> Void,
         showSupport: Binding<Bool>,
         showDocumentation: Binding<Bool>,
         showSettings: Binding<Bool>,
         onOrdersSelected: @escaping () -> Void,
         onParkedCartsSelected: @escaping () -> Void) {
        self.onExitSelected = onExitSelected
        self._showSupport = showSupport
        self._showDocumentation = showDocumentation
        self._showSettings = showSettings
        self.onOrdersSelected = onOrdersSelected
        self.onParkedCartsSelected = onParkedCartsSelected
    }

    var body: some View {
        let paymentModel = posModel.paymentModel
        HStack(spacing: metrics.spacing.small) {
            POSMenu {
                menuOptions(paymentModel: paymentModel)
            } label: {
                VStack(spacing: metrics.spacing.none) {
                    Spacer()
                    Image(systemName: "ellipsis")
                        .font(.posBodyLargeBold)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                        .foregroundStyle(fontColor)
                    Spacer()
                }
                .frame(width: Constants.size)
            }
            .accessibilityLabel(POSMenuAccessibility.moreActions)
            .accessibilityIdentifier("pos-menu-button")
            .background(backgroundColor)
            .cornerRadius(Constants.cornerRadius)
            .disabled(posModel.paymentState.card == .processingPayment)

            if shouldShowReaderStatus {
                CardReaderConnectionStatusView()
                    .foregroundStyle(fontColor)
                    .background(backgroundColor)
                    .cornerRadius(Constants.cornerRadius)
                    .disabled(posModel.paymentState.disablesCardReaderConnectionControl)
                    .disabled(horizontalSizeClass != .regular)
            }
        }
        .posModal(isPresented: $showProductRestrictionsModal, style: .informationModal) {
            SimpleProductsOnlyInformation(isPresented: $showProductRestrictionsModal)
        }
        .posModal(isPresented: $showBarcodeScanningModal, style: .barcodeScannerSetup) {
            POSBarcodeScannerSetup(isPresented: $showBarcodeScanningModal, analytics: analytics)
        }
        .frame(height: Constants.size)
        .background(Color.clear)
        .animation(.default, value: backgroundAppearance)
        .posShadow(.large, cornerRadius: Constants.cornerRadius)
    }
}

private extension POSFloatingControlView {
    var shouldShowReaderStatus: Bool {
        if featureFlags.isFeatureFlagEnabled(.pointOfSaleOtherPaymentMethods),
           !posModel.settingsController.paymentMethodPreferences.preferences.isCardEnabled {
            return false
        }
        return switch posModel.tapToPayAvailabilityController?.state {
        case .unavailable, nil: true
        case .available, .unknown: false
        }
    }

    @ViewBuilder private func menuOptions(paymentModel: POSPaymentModel) -> some View {
        if horizontalSizeClass == .regular || isPhoneLayout {
            POSMenuButton {
                analytics.track(event: WooAnalyticsEvent.PointOfSale.ordersMenuItemTapped())
                onOrdersSelected()
            } label: {
                Label(
                    title: { Text(Localization.orders) },
                    icon: { Image(systemName: "text.document") }
                )
            }

            if posModel.isParkingAvailable {
                POSMenuButton {
                    analytics.track(.pointOfSaleParkedCartsMenuItemTapped)
                    onParkedCartsSelected()
                } label: {
                    Label(
                        title: { Text(Self.parkedCartsTitle(count: posModel.parkedCartsController?.parkedCount)) },
                        icon: { Image(systemName: "tray.full") }
                    )
                }
                .accessibilityIdentifier("pos-parked-carts-menu-item")
            }

            POSMenuButton {
                analytics.track(.pointOfSaleSettingsMenuItemTapped)
                showSettings = true
            } label: {
                Label(
                    title: { Text(Localization.settings) },
                    icon: { Image(systemName: "gearshape") }
                )
            }
            .accessibilityIdentifier("pos-settings-menu-item")

            if canLockPOS {
                POSMenuButton {
                    // The menu can stay open while a payment starts.
                    guard !paymentModel.paymentState.isAutoLockSuppressing, orderListModel?.isCardPresentRefundInProgress != true else { return }
                    session.lock()
                } label: {
                    Label(
                        title: { Text(Localization.lockPOS) },
                        icon: { Image(systemName: "lock") }
                    )
                }
                .disabled(paymentModel.paymentState.isAutoLockSuppressing || orderListModel?.isCardPresentRefundInProgress == true)
                .accessibilityIdentifier("pos-lock-menu-item")
            }
        }

        POSMenuButton {
            analytics.track(.pointOfSaleExitMenuItemTapped)
            onExitSelected()
        } label: {
            Label(
                title: { Text(Localization.exitPointOfSale) },
                icon: { Image(systemName: "rectangle.portrait.and.arrow.forward") }
            )
        }
        .accessibilityIdentifier("pos-exit-menu-item")

        if let staff = session.currentStaff {
            POSDivider()

            POSStaffMenuRow(staff: staff)
                .posPadding(\.medium)
        }
    }

    private var isPhoneLayout: Bool {
        horizontalSizeClass == .compact
    }

    private var isRolesEnabled: Bool {
        featureFlags.isFeatureFlagEnabled(.pointOfSaleRoles)
    }

    /// Only offer Lock POS when an Admin PIN protects POS, so the lock screen always has a PIN to unlock with.
    private var canLockPOS: Bool {
        isRolesEnabled && session.isPINProtectionEnabled
    }
}

private extension POSFloatingControlView {
    var backgroundColor: Color {
        switch backgroundAppearance {
        case .primary:
            .posSurfaceContainerLow
        case .secondary:
            .posDisabledContainer
        }
    }

    var fontColor: Color {
        switch backgroundAppearance {
        case .primary:
            .posOnSurface
        case .secondary:
            Self.secondaryFontColor
        }
    }
}

extension POSFloatingControlView {
    static var secondaryFontColor: Color {
        .posOnDisabledContainer
    }
}

private extension POSFloatingControlView {
    enum Constants {
        static let size: CGFloat = 80
        static let cornerRadius: CGFloat = POSCornerRadiusStyle.medium.value
    }

    enum Localization {
        static let orders = NSLocalizedString(
            "pointOfSale.floatingButtons.orders.button.title",
            value: "Orders",
            comment: "The title of the menu button to access Point of Sale historical orders, shown in a fullscreen view."
        )

        static let lockPOS = NSLocalizedString(
            "pointOfSale.floatingButtons.lock.button.title",
            value: "Lock POS",
            comment: "The title of the menu button to lock Point of Sale, requiring PIN entry to continue."
        )

        static let exitPointOfSale = NSLocalizedString(
            "pointOfSale.floatingButtons.exit.button.title",
            value: "Exit POS",
            comment: "The title of the menu button to exit Point of Sale, shown in a popover menu." +
            "The action is confirmed in a modal."
        )

        static let parkedCarts = NSLocalizedString(
            "pos.savedCarts.menuItem.title",
            value: "Saved carts",
            comment: "The title of the Point of Sale menu button that opens the list of saved carts."
        )

        static let parkedCartsWithCount = NSLocalizedString(
            "pos.savedCarts.menuItem.titleWithCount",
            value: "Saved carts (%1$d)",
            comment: "The title of the Point of Sale menu button that opens the list of saved carts. %1$d is the number of saved carts."
        )

        static let settings = NSLocalizedString(
            "pointOfSale.floatingButtons.settings.button.title",
            value: "Settings",
            comment: "The title of the menu button to access Point of Sale settings."
        )
    }
}

extension POSFloatingControlView {
    static var lockPOSTitle: String {
        Localization.lockPOS
    }

    static func parkedCartsTitle(count: Int?) -> String {
        guard let count else {
            return Localization.parkedCarts
        }
        return String.localizedStringWithFormat(Localization.parkedCartsWithCount, count)
    }
}

#if DEBUG

#Preview("Reader Disconnected") {
    POSFloatingControlView(onExitSelected: {},
                           showSupport: .constant(false),
                           showDocumentation: .constant(false),
                           showSettings: .constant(false),
                           onOrdersSelected: {},
                           onParkedCartsSelected: {})
        .environment(\.posBackgroundAppearance, .primary)
        .environment(POSPreviewHelpers.makePreviewAggregateModel())
}

#Preview("Reader Connected") {
    let paymentService = CardPresentPaymentPreviewService()
    paymentService.readerConnectionStatus = .connected(.init(name: "", batteryLevel: 0.6))
    let posModel = POSPreviewHelpers.makePreviewAggregateModel(
        cardPresentPaymentService: paymentService
    )
    return POSFloatingControlView(onExitSelected: {},
                                  showSupport: .constant(false),
                                  showDocumentation: .constant(false),
                                  showSettings: .constant(false),
                                  onOrdersSelected: {},
                                  onParkedCartsSelected: {})
        .environment(\.posBackgroundAppearance, .primary)
        .environment(posModel)
}

#Preview("Parked Carts Available") {
    let controller = POSParkedCartsPreviewController(listState: .loaded(POSParkedCartsPreviewController.sampleCarts))
    return POSFloatingControlView(onExitSelected: {},
                                  showSupport: .constant(false),
                                  showDocumentation: .constant(false),
                                  showSettings: .constant(false),
                                  onOrdersSelected: {},
                                  onParkedCartsSelected: {})
        .environment(\.posBackgroundAppearance, .primary)
        .environment(POSPreviewHelpers.makePreviewAggregateModel(parkedCartsController: controller))
}

#Preview("Secondary/disabled Background") {
    POSFloatingControlView(onExitSelected: {},
                           showSupport: .constant(false),
                           showDocumentation: .constant(false),
                           showSettings: .constant(false),
                           onOrdersSelected: {},
                           onParkedCartsSelected: {})
        .environment(\.posBackgroundAppearance, .secondary)
        .environment(POSPreviewHelpers.makePreviewAggregateModel())
}

#Preview("Signed-in Operator") {
    let session = MockPOSAccessSession(
        currentStaff: POSLocalRole.cashier.staff
    )
    return POSFloatingControlView(onExitSelected: {},
                                  showSupport: .constant(false),
                                  showDocumentation: .constant(false),
                                  showSettings: .constant(false),
                                  onOrdersSelected: {},
                                  onParkedCartsSelected: {})
        .environment(\.posBackgroundAppearance, .primary)
        .environment(\.posAccessSession, session)
        .environment(POSPreviewHelpers.makePreviewAggregateModel())
}

#endif
