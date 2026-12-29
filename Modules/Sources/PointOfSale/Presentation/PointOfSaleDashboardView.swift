import SwiftUI
import WooFoundation

struct PointOfSaleDashboardView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(POSOrderListModel.self) private var orderListModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.posAnalytics) private var analytics
    @Environment(\.posExternalViews) private var externalViews
    @Environment(\.posExternalNavigation) private var navigation
    @Environment(\.posPINRecovery) private var pinRecovery
    @Environment(\.dismiss) private var dismiss
    @Environment(\.keyboardObserver) private var keyboardObserver
    @Environment(\.posAccessSession) private var session
    @Environment(\.posExternalViewContext) private var externalContext
    @Environment(\.posFeatureFlags) private var featureFlags
    @EnvironmentObject private var modalManager: POSModalManager
    @EnvironmentObject private var coverManager: POSFullScreenCoverManager

    @State private var exitFlow = POSExitFlow()
    @State private var showSupport: Bool = false
    @State private var showDocumentation: Bool = false
    @State private var settingsDestination: SettingsDestination?
    @State private var createOrderAfterSettings = POSNativePresentationDismissal()
    @State private var showsPINSetupReminder = false
    @State private var didTrackPINSetupReminder = false
    @State private var waitingTimeTracker: WaitingTimeTracker?
    @State private var hasReportedLoaded = false
    @State private var hasAppeared = false

    @State private var navigationPath: [POSNavigationDestination] = []
    @State private var floatingSize: CGSize = .zero
    @State private var floatingControlSuppressed: Bool = false
    @State private var itemListHidesCartButton: Bool = false
    @State private var phoneShowingCart: Bool = false
    @State private var phoneCartPresentationDetent: PresentationDetent = .medium
    private let httpsConfigurationNotice: POSHTTPSConfigurationNotice?
    private let opensAfterOnboardingGuide: Bool
    private let posOpenedLoadTracker: WaitingTimeTracker?
    private let onLoaded: () -> Void

    /// - Parameter posOpenedLoadTracker: started when POS opened, so `pos_loaded` includes the wait before the dashboard exists.
    init(httpsConfigurationNotice: POSHTTPSConfigurationNotice? = nil,
         opensAfterOnboardingGuide: Bool = false,
         posOpenedLoadTracker: WaitingTimeTracker? = nil,
         onLoaded: @escaping () -> Void = {}) {
        self.httpsConfigurationNotice = httpsConfigurationNotice
        self.opensAfterOnboardingGuide = opensAfterOnboardingGuide
        self.posOpenedLoadTracker = posOpenedLoadTracker
        self.onLoaded = onLoaded
    }

    private var viewStateCoordinator: PointOfSaleViewStateCoordinator {
        posModel.viewStateCoordinatorForView
    }

    private var itemsViewState: ItemsViewState {
        switch viewStateCoordinator.selectedItemListType {
        case .products(let searching):
            if searching {
                return posModel.purchasableItemsSearchController.itemsViewState
            } else {
                return posModel.purchasableItemsController.itemsViewState
            }
        case .coupons(let searching):
            if searching {
                return posModel.couponsSearchController.itemsViewState
            } else {
                return posModel.couponsController.itemsViewState
            }
        }
    }

    // MARK: View State

    enum ViewState: Equatable {
        case loading(catalogSyncState: POSCatalogSyncViewState? = nil)
        case ineligible(reason: POSIneligibleReason)
        case error(PointOfSaleErrorState)
        case content
    }

    private var viewState: ViewState {
        PointOfSaleDashboardViewHelper.determineViewState(
            eligibilityState: posModel.entryPointController.eligibilityState,
            itemsContainerState: itemsViewState.containerState
        )
    }

    var body: some View {
        @Bindable var posModel = posModel
        POSPushTransitionContainer(
            item: posModel.customAmountFlow,
            // Each custom amount step owns Back; the container must not also dismiss the flow.
            isBackGestureEnabled: false,
            onBack: { posModel.customAmountFlow = nil }
        ) {
            dashboardRoot
        } pushed: { flow in
            if let flow {
                POSCustomAmountFlowView(flow: flow)
            }
        }
        // Over the push container so the offline banner stays visible while Custom amount is open.
        .overlay {
            POSConnectivityView()
        }
        .environment(\.floatingControlAreaSize,
                      CGSizeMake(floatingSize.width + metrics.padding.medium,
                                 floatingSize.height + Constants.floatingControlVerticalOffset))
        .onChange(of: isPhoneLayout) { _, isPhoneLayout in
            if !isPhoneLayout {
                // These compact-only cover hosts are removed by the layout change.
                if phoneShowingBarcodeScannerSetup || phoneShowingParkCart {
                    coverManager.clearPresentation()
                }
                phoneShowingCart = false
                phoneShowingBarcodeScannerSetup = false
                phoneShowingParkCart = false
            }
        }
        .onChange(of: posModel.paymentState.cash) { oldValue, newValue in
            if PointOfSaleDashboardViewHelper.shouldResetCashAmountInput(oldValue: oldValue, newValue: newValue) {
                viewStateCoordinator.cashAmountInput = .init()
            }
        }
        .onPreferenceChange(POSHidesFloatingControlPreferenceKey.self) { hides in
            floatingControlSuppressed = hides
        }
        .onPreferenceChange(POSHidesCompactCartButtonPreferenceKey.self) { hides in
            itemListHidesCartButton = hides
        }
        .environment(\.posBackgroundAppearance, backgroundAppearance)
        .animation(.easeInOut, value: viewState == .loading())
        .background(Color.posSurface.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .ignoresSafeArea(.posBottomRegionsToIgnore(isCompact: isPhoneLayout,
                                                 isFullSizeKeyboardVisible: keyboardObserver.isFullSizeKeyboardVisible), edges: .bottom)
        .posModal(item: $posModel.cardPresentPaymentOnboardingViewContainer, style: .cardPaymentsOnboarding, onDismiss: {
            posModel.cancelCardPaymentsOnboarding()
        }) { factory in
            paymentsOnboardingView(from: factory)
        }
        .posModal(item: $posModel.cardPresentPaymentAlertViewModel,
                  style: .cardReaderConnection,
                  onDismiss: {
            posModel.cardPresentPaymentAlertViewModel?.onDismiss?()
        }) { alertType in
            PointOfSaleCardPresentPaymentAlert(alertType: alertType)
                .posInteractiveDismissDisabled(alertType.isDismissDisabled)
        }
        .posQuestionDialog(item: Binding(get: { exitFlow.confirmation }, set: { if $0 == nil { exitFlow.cancelConfirmation() } }),
                           onDismissCompleted: { request in
            exitFlow.confirmationDismissed(request, session: session, reason: POSManagerOverrideHandler.exitReason) {
                analytics.track(.pointOfSaleExitConfirmed)
                dismiss()
            }
        }) { request in
            .exitPOS(exit: { exitFlow.confirm(request) }, cancel: { exitFlow.cancelConfirmation() })
        }
        .posReceiptPrinting(router: navigationRouter)
        .posRootModal()
        .posManagerOverrideModal(handler: exitFlow.approvalHandler)
        .onDisappear {
            externalContext?.requestExit = nil
            exitFlow.cancel()
        }
        .onChange(of: ObjectIdentifier(session)) { exitFlow.cancel() }
        .onChange(of: session.accessScope) { exitFlow.cancel() }
        .posSheet(isPresented: $showSupport) {
            supportForm
                .interactiveDismissDisabled(true)
        }
        .posSheet(isPresented: $showDocumentation) {
            documentationView
        }
        .posFullScreenCover(item: $settingsDestination, dismissOnLock: false, onDismiss: {
            createOrderAfterSettings.takeAction(in: session, action: { navigation.navigateToCreateOrder() })?()
        }) { destination in
            POSSettingsView(settingsController: posModel.settingsController,
                            initialSelection: destination.initialSelection,
                            initialSecuritySource: destination.securitySource)
        }
        .environment(\.posExternalNavigation, helpNavigation)
        .posFullScreenCover(isPresented: $showOrders, dismissOnLock: false) {
            POSOrdersView(isPresented: $showOrders)
        }
        .posFullScreenCover(isPresented: $showParkedCarts, onDismiss: showCartAfterResumingParkedCart) {
            POSParkedCartsListView(isPresented: $showParkedCarts, onResumed: { showsCartAfterParkedCartDismissal = true })
        }
        .onChange(of: posModel.customAmountFlow) { _, flow in
            // Editing starts from the phone cart sheet, which would otherwise stay over the form.
            if flow != nil {
                phoneShowingCart = false
            }
        }
        .onChange(of: settingsDestination) { oldValue, newValue in
            guard newValue == nil, oldValue != nil else { return }
            Task {
                await posModel.checkStaleSyncStatus()
            }
        }
        .onChange(of: session.isLocked) { _, isLocked in
            guard isLocked else {
                refreshSecurityPresentation()
                return
            }
            exitFlow.cancel()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            posModel.settingsController.securityController?.finishGuidedAccessSettingsVisitIfStillUnlocked()
            refreshSecurityPresentation()
        }
        .onChange(of: posModel.entryPointController.eligibilityState) { oldValue, newValue in
            guard case .eligible = newValue, oldValue != newValue else { return }
            loadItemsWhenEligible()
        }
        .onChange(of: posModel.settingsController.securityController?.isVisible) { _, _ in
            refreshSecurityPresentation()
        }
        .onAppear {
            externalContext?.requestExit = { [weak flow = exitFlow, weak payment = posModel.paymentModel,
                                              weak modal = modalManager, weak cover = coverManager, session, analytics] action in
                guard payment?.paymentState.isAutoLockSuppressing == false, modal?.isPresented == false, cover?.isPresented == false else { return }
                flow?.request(session: session) {
                    analytics.track(.pointOfSaleExitConfirmed)
                    action()
                }
            }
            refreshSecurityPresentation()
            if hasAppeared {
                trackTimeForInitialLoadingState()
            } else {
                waitingTimeTracker = posOpenedLoadTracker ?? WaitingTimeTracker(trackScenario: .pointOfSaleLoaded)
            }
            // The dashboard is created only after the access session and the onboarding guide, so it can
            // open straight to content and no change to content would track it as loaded.
            if PointOfSaleDashboardViewHelper.tracksLoadedOnAppear(isFirstAppearance: !hasAppeared, viewState: viewState) {
                trackElapsedTimeForInitialLoadingState()
            }
            hasAppeared = true
            loadItemsWhenEligible()
        }
        // Lock dismissal skips onDismiss, so only the merchant's choice acknowledges the reminder.
        .posQuestionDialog(isPresented: $showsPINSetupReminder,
                           onDismiss: { pinRecovery.acknowledgePINSetupReminder() },
                           onAppear: trackPINSetupReminder) {
            POSQuestionDialog(title: Localization.pinSetupReminderTitle,
                              message: Localization.pinSetupReminderMessage,
                              primaryAction: .init(title: Localization.pinSetupReminderSetUp,
                                                   accessibilityIdentifier: "pos-pin-recovery-reminder-set-up", action: {
                dismissPINSetupReminder()
                settingsDestination = .recoveryReminder
            }),
                              cancelAction: .init(title: Localization.pinSetupReminderMaybeLater,
                                                  accessibilityIdentifier: "pos-pin-recovery-reminder-maybe-later",
                                                  action: dismissPINSetupReminder))
        }
        .onChange(of: viewState) { oldValue, newValue in
            if newValue == .content && oldValue != newValue {
                trackElapsedTimeForInitialLoadingState()
                refreshSecurityPresentation()
            }
        }
        .onChange(of: coverManager.isPresented || modalManager.isPresented) { _, _ in
            refreshSecurityPresentation()
        }
    }

    private var dashboardRoot: some View {
        Group {
            switch viewState {
            case .loading(let catalogSyncState):
                PointOfSaleLoadingView(
                    catalogSyncState: catalogSyncState,
                    onExit: { requestExit(confirmingFirst: false) }
                )
                    .transition(.opacity)
            case .ineligible(let reason):
                POSIneligibleView(reason: reason, onRefresh: {
                    try await posModel.entryPointController.refreshEligibility(reason: reason)
                }, onExit: { requestExit(confirmingFirst: false) })
                .frame(maxWidth: .infinity)
            case .error(let error):
                PointOfSaleItemListFullscreenErrorView(error: error, onAction: {
                    if error.errorType == .initialCatalogSyncError {
                        analytics.track(event: WooAnalyticsEvent.LocalCatalog.splashScreenRetryTapped())
                    }

                    Task {
                        switch viewStateCoordinator.selectedItemListType {
                        case .products(search: false):
                            await posModel.purchasableItemsController.loadItems(base: .root)
                        case .products(search: true):
                            await posModel.purchasableItemsSearchController.loadItems(base: .root)
                        case .coupons(search: false):
                            await posModel.couponsSearchController.loadItems(base: .root)
                        case .coupons(search: true):
                            await posModel.couponsSearchController.loadItems(base: .root)
                        }
                    }
                }, onExit: error.errorType == .initialCatalogSyncError ? { // TODO: WOOMOB-1692 remove specialisation of errors if possible
                    requestExit(confirmingFirst: false)
                } : nil)
            case .content:
                contentView
                    .accessibilitySortPriority(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Anchor the controls to stable dashboard bounds. The product-list banner can briefly
        // report its own ideal height while POS is being presented, which must not drive this position.
        .overlay(alignment: .bottomLeading) {
            POSFloatingControlView(onExitSelected: { requestExit() },
                                   showSupport: $showSupport,
                                   showDocumentation: $showDocumentation,
                                   showSettings: Binding(get: { settingsDestination != nil },
                                                         set: { settingsDestination = $0 ? .root : nil }),
                                   onOrdersSelected: presentOrders,
                                   onParkedCartsSelected: presentParkedCarts)
            .offset(x: metrics.padding.medium, y: -Constants.floatingControlVerticalOffset)
            .padding(.bottom, metrics.padding.medium)
            .trackSize(size: $floatingSize)
            .accessibilitySortPriority(1)
            .renderedIf(viewState.showsFloatingControl && !isPhoneLayout && !floatingControlSuppressed)
        }
    }

    private var navigationRouter: POSNavigationRouter {
        POSNavigationRouter(navigationPath: $navigationPath)
    }

    @ViewBuilder
    private var contentView: some View {
        if isPhoneLayout {
            phoneContentView
        } else {
            tabletContentView
        }
    }

    private var isPhoneLayout: Bool {
        horizontalSizeClass == .compact
    }

    @ViewBuilder
    private var phoneContentView: some View {
        @Bindable var viewStateCoordinator = viewStateCoordinator
        // The items list and checkout are siblings, never nested: ItemListView carries its own
        // NavigationStack for product drill-down, and nesting stacks breaks .navigationDestination
        // resolution for pushed views. Checkout gets its own stack for cash payment, email receipt, etc.
        POSPushTransitionContainer(
            item: phoneCheckoutScreen,
            isBackGestureEnabled: canExitFinalizingOnPhone && navigationPath.isEmpty,
            animatesPop: { $0 != .paymentSuccess },
            onBack: { posModel.addMoreToCart() }
        ) {
            GeometryReader { _ in
                let showsCartButton = PointOfSaleDashboardViewHelper.showsCompactCartButton(
                    cartIsEmpty: posModel.cart.isEmpty,
                    floatingControlSuppressed: floatingControlSuppressed,
                    isFullSizeKeyboardVisible: keyboardObserver.isFullSizeKeyboardVisible,
                    itemListHidesCartButton: itemListHidesCartButton
                )
                VStack(spacing: metrics.spacing.none) {
                    ItemListView(
                        selectedItemListType: $viewStateCoordinator.selectedItemListType,
                        searchTerm: $viewStateCoordinator.searchTerm,
                        httpsConfigurationNotice: httpsConfigurationNotice,
                        phoneHeaderAccessoryBuilder: { context in
                            AnyView(phoneOverflowMenu(
                                canCreateCoupon: context.canCreateCoupon,
                                onCreateCoupon: context.onCreateCoupon
                            ))
                        }
                    )
                    if showsCartButton {
                        phoneCartButton
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: Constants.cartButtonAppearanceDuration), value: showsCartButton)
            }
        } pushed: { stage in
            if stage != nil {
                NavigationStack(path: $navigationPath) {
                    phoneTotalsContainer
                        .posNavigationDestinations()
                }
                .environment(\.posNavigationRouter, navigationRouter)
            }
        }
        .onChange(of: posModel.paymentState.cash) { _, newValue in
            if newValue == .collectingCash,
               case .loaded(let totals) = posModel.orderState {
                navigationRouter.pushCash(orderTotal: totals.orderTotal)
            }
        }
        // Mirror tablet navigation so secondary payment state changes push their focused screens.
        .onChange(of: posModel.paymentState.scanToPay) { oldValue, newValue in
            if newValue.isShowingQRCode, !oldValue.isShowingQRCode,
               case .loaded(let totals) = posModel.orderState {
                navigationRouter.pushScanToPay(orderTotal: totals.orderTotal)
            } else if newValue == .paymentSuccess {
                // An earlier QR payment can be found from the cash or mark-as-paid screen.
                navigationRouter.popToRoot()
            }
        }
        .onChange(of: posModel.paymentState.markAsPaid) { oldValue, newValue in
            if newValue == .confirming, oldValue == .idle,
               case .loaded(let totals) = posModel.orderState {
                navigationRouter.pushMarkAsPaid(orderTotal: totals.orderTotal)
            } else if newValue == .paymentSuccess {
                navigationRouter.popToRoot()
            }
        }
        .onChange(of: posModel.orderStage) { _, newStage in
            // Dismiss the cart sheet automatically when checkout starts so the user lands
            // on the totals view rather than seeing cart fading away.
            if newStage == .finalizing {
                phoneShowingCart = false
            }
        }
        .onChange(of: posModel.cart.isEmpty) { _, cartIsEmpty in
            guard PointOfSaleDashboardViewHelper.shouldDismissCompactCartSheet(isPhoneLayout: isPhoneLayout,
                                                                               cartIsEmpty: cartIsEmpty) else {
                return
            }
            phoneShowingCart = false
        }
        .onChange(of: posModel.cart.latestScannedItemID) { _, itemID in
            // Auto-opens the cart sheet on scan
            guard itemID != nil,
                  PointOfSaleDashboardViewHelper.shouldAutoOpenCartOnScan(isPhoneLayout: isPhoneLayout,
                                                                          orderStage: posModel.orderStage) else {
                return
            }
            phoneCartPresentationDetent = .large
            phoneShowingCart = true
        }
        .posSheet(isPresented: $phoneShowingCart) {
            phoneCartSheetView
                .presentationDetents([.medium, .large], selection: $phoneCartPresentationDetent)
                .presentationDragIndicator(.visible)
        }
        // Phone-only cover presented at the dashboard level: barcode scanner setup, triggered
        // from the cart sheet.
        .if(isPhoneLayout) { view in
            view
                .posFullScreenCover(isPresented: $phoneShowingBarcodeScannerSetup) {
                    // A full-screen cover isn't a presented modal, so measure the cover for the size the setup lays out in.
                    GeometryReader { proxy in
                        POSBarcodeScannerSetup(isPresented: $phoneShowingBarcodeScannerSetup, analytics: analytics)
                            .environment(\.posModalParentSize, proxy.size)
                            .posModalHeader(POSModalStyle.barcodeScannerSetup.header,
                                            dismissAction: { phoneShowingBarcodeScannerSetup = false })
                            .environment(\.posModalCompactStyle, POSModalStyle.barcodeScannerSetup.compactStyle)
                    }
                    .background(Color.posSurfaceBright.ignoresSafeArea())
                }
                .posFullScreenCover(isPresented: $phoneShowingParkCart, onDismiss: {
                    // Closing without parking goes back to the cart the cashier came from.
                    // The notice waits for the cover to go, so it is not spent behind it.
                    if phoneCartWasParked {
                        phoneShowingCartParkedNotice = true
                    } else {
                        phoneShowingCart = true
                    }
                    phoneCartWasParked = false
                }) {
                    POSParkCartView(itemCount: posModel.cart.parkedItemCount,
                                    onPark: phoneParkCart,
                                    onClose: { phoneShowingParkCart = false })
                        .background(Color.posSurfaceBright.ignoresSafeArea())
                }
                .overlay(alignment: .top) {
                    if phoneShowingCartParkedNotice {
                        POSCartParkedNotice()
                            .padding(metrics.padding.medium)
                    }
                }
                .posHidesCartParkedNotice($phoneShowingCartParkedNotice)
                .animation(.spring(duration: 0.2), value: phoneShowingCartParkedNotice)
        }
        .background(Color.posSurface.ignoresSafeArea())
    }

    private func phoneParkCart(name: String?) async -> Bool {
        do {
            try await posModel.parkCart(name: name)
            phoneCartWasParked = true
            return true
        } catch {
            return false
        }
    }

    private var phoneCheckoutScreen: PhoneCheckoutScreen? {
        switch posModel.orderStage {
        case .building:
            return nil
        case .finalizing:
            return posModel.paymentState.isSuccess ? .paymentSuccess : .checkout
        }
    }

    private var canExitFinalizingOnPhone: Bool {
        !CartViewHelper().shouldPreventCartEditing(paymentState: posModel.paymentState)
    }

    /// Wraps `TotalsView` with an in-screen `POSPageHeaderView` back button so the phone totals
    /// view follows the same pattern as cash payment, settings, and orders — instead of a
    /// system nav bar back button.
    private var phoneTotalsContainer: some View {
        VStack(spacing: 0) {
            if !posModel.paymentState.shownFullScreen {
                // Hide the Checkout header on the in-pane states that take
                // over the totals area: card `processingPayment` /
                // `paymentError` / `cardPaymentSuccessful`, plus the
                // success state of cash / scan-to-pay / mark-as-paid. In all
                // those the merchant is on a focused payment view and the
                // back-to-cart arrow is already disabled (the cart can't be
                // edited mid-flow or post-success) — the header is noise.
                POSPageHeaderView(
                    title: Localization.phoneCheckoutTitle,
                    backButtonConfiguration: .init(
                        state: canExitFinalizingOnPhone ? .enabled : .disabled,
                        action: { posModel.addMoreToCart() },
                        accessibilityIdentifier: "pos-cart-back-button"
                    )
                )
            }
            TotalsView(onOpenPaymentSettings: { settingsDestination = .payments },
                       isCoveredBySettings: settingsDestination != nil)
        }
        .background(Color.posSurface.ignoresSafeArea())
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .toolbar(.hidden, for: .navigationBar)
    }

    @State private var showOrders: Bool = false
    @State private var showParkedCarts: Bool = false
    @State private var showsCartAfterParkedCartDismissal: Bool = false
    @State private var phoneShowingBarcodeScannerSetup: Bool = false
    @State private var phoneShowingParkCart: Bool = false
    @State private var phoneShowingCartParkedNotice: Bool = false
    @State private var phoneCartWasParked: Bool = false
    @State private var phoneCartButtonPulse: Bool = false

    @ViewBuilder
    private func phoneOverflowMenu(canCreateCoupon: Bool,
                                   onCreateCoupon: @escaping () -> Void) -> some View {
        let paymentModel = posModel.paymentModel
        let staff = session.currentStaff
        POSMenu {
            // Top of the menu when on the Coupons tab, so the create-coupon entry
            // sits at the natural "primary action" slot for that tab.
            if canCreateCoupon {
                POSMenuButton(action: onCreateCoupon) {
                    Label(Localization.phoneMenuCreateCoupon, systemImage: "plus")
                }
            }
            POSMenuButton {
                analytics.track(.pointOfSaleSettingsMenuItemTapped)
                settingsDestination = .root
            } label: {
                Label(Localization.phoneMenuSettings, systemImage: "gearshape")
            }
            .accessibilityIdentifier("pos-settings-menu-item")
            POSMenuButton {
                analytics.track(event: WooAnalyticsEvent.PointOfSale.ordersMenuItemTapped())
                presentOrders()
            } label: {
                Label(Localization.phoneMenuOrders, systemImage: "text.document")
            }
            if posModel.isParkingAvailable {
                POSMenuButton {
                    analytics.track(.pointOfSaleParkedCartsMenuItemTapped)
                    presentParkedCarts()
                } label: {
                    Label(POSFloatingControlView.parkedCartsTitle(count: posModel.parkedCartsController?.parkedCount),
                          systemImage: "tray.full")
                }
                .accessibilityIdentifier("pos-parked-carts-menu-item")
            }
            if session.isPINProtectionEnabled {
                POSMenuButton {
                    // The menu can stay open while a payment starts.
                    guard !paymentModel.paymentState.isAutoLockSuppressing, !orderListModel.isCardPresentRefundInProgress else { return }
                    session.lock()
                } label: {
                    Label(POSFloatingControlView.lockPOSTitle, systemImage: "lock")
                }
                .disabled(paymentModel.paymentState.isAutoLockSuppressing || orderListModel.isCardPresentRefundInProgress)
                .accessibilityIdentifier("pos-lock-menu-item")
            }
            POSMenuButton {
                analytics.track(.pointOfSaleExitMenuItemTapped)
                requestExit()
            } label: {
                Label(Localization.phoneMenuExit, systemImage: "rectangle.portrait.and.arrow.forward")
            }
            .accessibilityIdentifier("pos-exit-menu-item")
            if let staff {
                POSDivider()
                POSStaffMenuRow(staff: staff)
                    .posPadding(\.medium)
            }
        } label: {
            Circle()
                .foregroundColor(.posSurfaceContainerLow)
                .overlay {
                    Image(systemName: "ellipsis")
                        .font(.posButtonSymbolSmall)
                        .foregroundColor(.posOnSurface)
                        .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
                }
                .frame(width: POSHeaderLayoutConstants.minHeight, height: POSHeaderLayoutConstants.minHeight)
                .fixedSize()
        }
        .accessibilityLabel(Localization.phoneMenuAccessibilityLabel)
        .accessibilityShowsLargeContentViewer {
            Label(Localization.phoneMenuAccessibilityLabel, systemImage: "ellipsis")
        }
        .accessibilityIdentifier("pos-compact-overflow-menu")
    }

    private var phoneCartItemsCount: Int {
        posModel.cart.totalItemCount
    }

    private var phoneCartButton: some View {
        Button {
            phoneCartPresentationDetent = .medium
            phoneShowingCart = true
        } label: {
            HStack(spacing: metrics.spacing.small) {
                Text(Localization.phoneCartTitle)
                phoneCartCountChip
                    .layoutPriority(1)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .animation(.snappy(duration: 0.25), value: phoneCartItemsCount)
        }
        .buttonStyle(POSFilledButtonStyle(size: .normal))
        .posBottomButtonPadding()
        // Quick pulse to confirm an item was added — only on count increases, so removing items
        // doesn't bounce the button distractingly.
        .scaleEffect(phoneCartButtonPulse ? 1.04 : 1.0)
        .onChange(of: phoneCartItemsCount) { oldValue, newValue in
            guard newValue > oldValue else { return }
            withAnimation(.spring(response: 0.18, dampingFraction: 0.5)) {
                phoneCartButtonPulse = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                    phoneCartButtonPulse = false
                }
            }
        }
        .accessibilityIdentifier("pos-compact-cart-button")
    }

    private var phoneCartCountChip: some View {
        POSCartCountChipLayout(verticalOverhang: metrics.padding.xSmall) {
            Text(phoneCartItemsCount, format: .number)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(phoneCartItemsCount)))
                .padding(.horizontal, metrics.padding.small)
        }
        .background {
            // Drawn taller than the text without adding to the layout, so the button keeps its height.
            Capsule()
                .fill(.foreground.opacity(0.2))
                .padding(.vertical, -metrics.padding.xSmall)
        }
    }

    private var phoneCartSheetView: some View {
        // Drag indicator + swipe-down handle dismissal; an explicit close button isn't needed.
        // The barcode-scanner trigger is lifted to the dashboard level (via the closure here)
        // so it presents above the cart sheet rather than being torn down by POSSheet's
        // coverManager interaction.
        var cart = CartView()
        cart.onPresentBarcodeScannerSetup = {
            phoneShowingCart = false
            // Tiny delay so the cart sheet finishes dismissing before the cover presents,
            // otherwise iOS rejects the simultaneous transitions and nothing shows.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                phoneShowingBarcodeScannerSetup = true
            }
        }
        cart.onPresentParkCart = {
            phoneShowingCart = false
            // Same as the scanner setup: let the cart sheet finish dismissing first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                phoneShowingParkCart = true
            }
        }
        return cart
            .background(Color.posSurface)
            // Keep scanning available while the cart sheet is open: ItemListView's scanner is
            // gated off whenever a POSSheetManager sheet is presented (this one included), so
            // without this a scan with the sheet open would silently do nothing.
            .barcodeScanning(enabled: Binding(get: { posModel.orderStage == .building && !modalManager.isPresented }, set: { _ in })) { result in
                posModel.barcodeScanned(result)
            }
    }

    private var tabletContentView: some View {
        @Bindable var viewStateCoordinator = viewStateCoordinator
        return GeometryReader { geometry in
            let isBuilding = posModel.orderStage == .building
            let layout = POSBookPoseLayout(geometry: geometry,
                                           defaultLeadingFraction: isBuilding ? 1 - Constants.cartWidth : Constants.cartWidth)
            let productsWidth = layout.spacing > 0 ? layout.leadingWidth : geometry.size.width * (1 - Constants.cartWidth)
            let cartWidth = isBuilding ? layout.trailingWidth : layout.leadingWidth
            let checkoutWidth = isBuilding ? layout.leadingWidth : layout.trailingWidth
            let dashboardWidth = productsWidth + layout.spacing + geometry.size.width
            let dashboardOffset: CGFloat = isBuilding ? 0 : -(productsWidth + layout.spacing)

            HStack(spacing: layout.spacing) {
                ItemListView(selectedItemListType: $viewStateCoordinator.selectedItemListType,
                             searchTerm: $viewStateCoordinator.searchTerm,
                             httpsConfigurationNotice: httpsConfigurationNotice)
                    .frame(width: productsWidth)
                    .accessibilitySortPriority(posModel.orderStage == .building ? 2 : 0)
                    .allowsHitTesting(posModel.orderStage == .building)

                NavigationStack(path: $navigationPath) {
                    HStack(spacing: layout.spacing) {
                        if showsCartDuringCheckout {
                            CartView()
                                .frame(width: cartWidth)
                                .accessibilitySortPriority(1)
                        }

                        let totalsWidth = showsCartDuringCheckout ? checkoutWidth : geometry.size.width

                        TotalsView(onOpenPaymentSettings: { settingsDestination = .payments },
                                   isCoveredBySettings: settingsDestination != nil)
                            .background(Color.posSurface)
                            .frame(width: totalsWidth)
                            .accessibilitySortPriority(posModel.orderStage == .finalizing ? 2 : 0)
                            .allowsHitTesting(posModel.orderStage == .finalizing)
                    }
                    // Accept the navigation stack's proposed width without centering the wider, fixed-size panes.
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    // Paint the fold gap inside the stack; its hosting background covers the dashboard backdrop.
                    .background(tabletBackground(layout))
                    .posNavigationDestinations()
                }
                .scrollContentBackground(.hidden)
                .background(Color.posSurface)
                .frame(width: geometry.size.width)
            }
            .frame(width: dashboardWidth, alignment: .leading)
            .offset(x: dashboardOffset)
            .onChange(of: posModel.paymentState.scanToPay) { oldValue, newValue in
                if newValue.isShowingQRCode, !oldValue.isShowingQRCode,
                   case .loaded(let totals) = posModel.orderState {
                    navigationRouter.pushScanToPay(orderTotal: totals.orderTotal)
                } else if newValue == .paymentSuccess {
                    // An earlier QR payment can be found from the cash or mark-as-paid screen.
                    navigationRouter.popToRoot()
                }
            }
            .onChange(of: posModel.paymentState.cash) { _, newValue in
                if newValue == .collectingCash,
                   case .loaded(let totals) = posModel.orderState {
                    navigationRouter.pushCash(orderTotal: totals.orderTotal)
                }
            }
            // Mark-as-paid moves through the same NavigationStack as cash and scan-to-pay
            // rather than as a modal overlay. Push on .confirming → render the inline
            // confirmation in the right pane → pop on .paymentSuccess so TotalsView's
            // existing success UI takes over (matching cash/scan-to-pay's flow).
            .onChange(of: posModel.paymentState.markAsPaid) { oldValue, newValue in
                if newValue == .confirming, oldValue == .idle,
                   case .loaded(let totals) = posModel.orderState {
                    navigationRouter.pushMarkAsPaid(orderTotal: totals.orderTotal)
                } else if newValue == .paymentSuccess {
                    navigationRouter.popToRoot()
                }
            }
            .animation(.default, value: posModel.orderStage)
            .animation(.default, value: posModel.paymentState.card.shownFullScreen)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
            .clipped()
            .background(tabletBackground(layout))
            .environment(\.posContentPaddingContext, layout.contentPadding)
            .posBookPoseAnimation(layout)
        }
        .environment(\.posNavigationRouter, navigationRouter)
    }

    private var showsCartDuringCheckout: Bool {
        !posModel.paymentState.card.shownFullScreen
            && posModel.paymentState.cash != .paymentSuccess
            && posModel.paymentState.scanToPay != .paymentSuccess
            && posModel.paymentState.markAsPaid != .paymentSuccess
            && posModel.paymentState.freeOrder != .completed
    }

    private func tabletBackground(_ layout: POSBookPoseLayout) -> some View {
        let showsCartBackground = showsCartDuringCheckout && navigationPath.isEmpty
        return HStack(spacing: 0) {
            if posModel.orderStage == .building {
                Color.clear
                    .frame(width: layout.backgroundLeadingWidth)
                    .background(Color.posSurface.ignoresSafeArea(.all, edges: [.top, .bottom, .leading]))
                Color.clear
                    .background(Color.posSurfaceBright.ignoresSafeArea(.all, edges: [.top, .bottom, .trailing]))
            } else {
                if showsCartBackground {
                    Color.clear
                        .frame(width: layout.backgroundLeadingWidth)
                        .background(Color.posSurfaceBright.ignoresSafeArea(.all, edges: [.top, .bottom, .leading]))
                }
                Color.clear
                    .background {
                        tabletPaymentBackgroundColor
                            .background(Color.posSurface)
                            .ignoresSafeArea(.all, edges: showsCartBackground ? [.top, .bottom, .trailing] : .all)
                    }
            }
        }
        .background(Color.posSurface)
    }

    private var tabletPaymentBackgroundColor: Color {
        switch navigationPath.last {
        case .cashPayment, .emailReceipt:
            return .posSurfaceBright
        case .scanToPay, .markAsPaid:
            return .posSurface
        case nil:
            return POSPaymentViewHelper().paymentBackgroundColor(for: posModel.paymentState)
        }
    }

    private var backgroundAppearance: POSBackgroundAppearanceKey.Appearance {
        posModel.paymentState.card != .processingPayment ? .primary : .secondary
    }

    private var helpNavigation: POSExternalNavigationProviding {
        guard settingsDestination != nil else { return navigation }
        return SettingsNavigation {
            createOrderAfterSettings.presented(in: session)
            settingsDestination = nil
        }
    }

    private struct SettingsNavigation: POSExternalNavigationProviding {
        let closeSettings: () -> Void

        func navigateToCreateOrder() {
            closeSettings()
        }
    }

    private enum SettingsDestination: String, Identifiable {
        case root, security, recoveryReminder, payments
        var id: Self { self }
        var initialSelection: POSSettingsView.SidebarNavigation? {
            switch self {
            case .root: nil
            case .security, .recoveryReminder: .security
            case .payments: .payments
            }
        }
        var securitySource: POSSecurityOpenSource { self == .recoveryReminder ? .recoveryReminder : .settings }
    }

    private func refreshSecurityPresentation() {
        let isPresentationBlocked = coverManager.isPresented || modalManager.isPresented
        let securityController = posModel.settingsController.securityController
        let canOpenSecurity = viewState == .content && !isPresentationBlocked && settingsDestination == nil
        if securityController?.prepareGuidedAccessGuideResume(canPresent: canOpenSecurity) == true {
            settingsDestination = .security
            return
        }
        let action = PointOfSaleDashboardViewHelper.pinSetupReminderAction(
            viewState: viewState, isLocked: session.isLocked, isPending: pinRecovery.isPINSetupReminderPending,
            hasAdminPIN: session.isPINProtectionEnabled,
            isSecurityVisible: securityController?.isVisible == true,
            isPresentationBlocked: isPresentationBlocked
        )
        switch action {
        case .none:
            break
        case .acknowledge:
            pinRecovery.acknowledgePINSetupReminder()
        case .show:
            showsPINSetupReminder = true
        }
    }

    private func dismissPINSetupReminder() {
        showsPINSetupReminder = false
    }

    private func trackPINSetupReminder() {
        guard showsPINSetupReminder, !didTrackPINSetupReminder else { return }
        didTrackPINSetupReminder = true
        analytics.track(.pointOfSalePINRecoveryReminderShown)
    }
}

private extension PointOfSaleDashboardView {
    var supportForm: some View {
        NavigationView {
            externalViews.createSupportFormView(isPresented: $showSupport, sourceTag: Constants.supportTag)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(Localization.supportCancel) {
                            showSupport = false
                        }
                    }
                }
                .navigationViewStyle(.stack)
        }
    }

    var documentationView: some View {
        SafariView(url: POSConstants.URLs.pointOfSaleDocumentation.asURL())
    }

    func paymentsOnboardingView(from factory: CardPresentPaymentOnboardingViewContainer) -> some View {
        factory.configuration.showSupport = { [weak posModel] in
            posModel?.cancelCardPaymentsOnboarding()
            showSupport = true
        }

        return PointOfSaleCardPresentPaymentOnboardingView(viewModel: .init(onboardingViewContainer: factory,
                                                                            onDismissTap: {
            posModel.cancelCardPaymentsOnboarding()
        }))
        .onAppear {
            posModel.trackCardPaymentsOnboardingShown()
        }
    }
}

private extension PointOfSaleDashboardView {
    func trackTimeForInitialLoadingState() {
        waitingTimeTracker = WaitingTimeTracker(trackScenario: .pointOfSaleLoaded)
    }

    func trackElapsedTimeForInitialLoadingState() {
        if let waitingTimeTracker {
            let syncStrategy = posModel.isLocalCatalogEligible ? "local_catalog" : "remote"
            var properties: [String: WooAnalyticsEventPropertyType] = [
                "sync_strategy": syncStrategy,
                "after_onboarding_guide": opensAfterOnboardingGuide ? "true" : "false"
            ]
            let isDeviceSecurityActive = featureFlags.isFeatureFlagEnabled(.pointOfSaleRoles) ? UIAccessibility.isGuidedAccessEnabled : nil
            properties.merge(session.loadedAnalyticsProperties(isDeviceSecurityActive: isDeviceSecurityActive)) { $1 }
            let event = waitingTimeTracker.end(using: .milliseconds, additionalProperties: properties)
            analytics.track(event: event)
            self.waitingTimeTracker = nil
        }
        // Independent of the loaded-time tracking above: the onboarding guide stops showing once POS has loaded.
        if !hasReportedLoaded {
            hasReportedLoaded = true
            onLoaded()
        }
    }

    func loadItemsWhenEligible() {
        Task { @MainActor in
            await posModel.purchasableItemsController.loadItems(base: .root)
            await posModel.couponsController.loadItems(base: .root)
            await posModel.popularPurchasableItemsController.loadItems(base: .root)
        }
    }

    func presentOrders() {
        posModel.leaveCheckout()
        showOrders = true
    }

    func presentParkedCarts() {
        showParkedCarts = true
    }

    /// The phone cart is a sheet, so it opens once the list has finished closing.
    func showCartAfterResumingParkedCart() {
        guard showsCartAfterParkedCartDismissal else { return }
        showsCartAfterParkedCartDismissal = false
        guard isPhoneLayout else { return }
        phoneCartPresentationDetent = .large
        phoneShowingCart = true
    }

    func requestExit(confirmingFirst: Bool = true) {
        if confirmingFirst {
            exitFlow.request(session: session)
        } else {
            exitFlow.requestWithoutConfirmation(session: session, reason: POSManagerOverrideHandler.exitReason) {
                dismiss()
            }
        }
    }
}

/// Keeps the chip at least as wide as its capsule is tall, so one digit renders as a circle.
private struct POSCartCountChipLayout: Layout {
    let verticalOverhang: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else {
            return .zero
        }
        let size = content.sizeThatFits(proposal)
        return CGSize(width: max(size.width, size.height + 2 * verticalOverhang), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: proposal)
    }
}

struct FloatingControlAreaSizeKey: EnvironmentKey {
    static let defaultValue = CGSize.zero
}

extension EnvironmentValues {
    var floatingControlAreaSize: CGSize {
        get { self[FloatingControlAreaSizeKey.self] }
        set { self[FloatingControlAreaSizeKey.self] = newValue }
    }
}

private extension PointOfSaleDashboardView {
    enum PhoneCheckoutScreen {
        case checkout
        case paymentSuccess
    }

    enum Constants {
        // For the moment we're just considering landscape for the POS mode
        // https://github.com/woocommerce/woocommerce-ios/issues/13251
        static let cartWidth: CGFloat = 0.35
        static let floatingControlVerticalOffset: CGFloat = 0
        static let cartButtonAppearanceDuration: TimeInterval = 0.25
        static let supportTag = "origin:point-of-sale"
    }

    enum Localization {
        static let pinSetupReminderTitle = NSLocalizedString(
            "pos.pinRecovery.setupReminder.setUpAccessControlAgain.title", value: "Set up access control again",
            comment: "Title of the reminder after returning to POS following a Forgot PIN log out."
        )
        static let pinSetupReminderMessage = NSLocalizedString(
            "pos.pinRecovery.setupReminder.pinProtectionOff.message",
            value: "PIN protection is off. Set up a new Admin PIN to manage what your team can do in POS.",
            comment: "Explains that PIN protection is off after a Forgot PIN log out and how to set it up again."
        )
        static let pinSetupReminderSetUp = NSLocalizedString(
            "pos.pinRecovery.setupReminder.setUpAccessControl", value: "Set up access control",
            comment: "Closes the PIN setup reminder and opens POS Settings, Security."
        )
        static let pinSetupReminderMaybeLater = NSLocalizedString(
            "pos.pinRecovery.setupReminder.maybeLater", value: "Maybe later",
            comment: "Closes the PIN setup reminder without opening POS Settings."
        )
        static let supportCancel = NSLocalizedString(
            "pointOfSaleDashboard.support.cancel",
            value: "Cancel",
            comment: "Button to dismiss the support form from the POS dashboard."
        )
        static let phoneCartTitle = NSLocalizedString(
            "pointOfSaleDashboard.phone.cartTitle",
            value: "Cart",
            comment: "Phone-only floating button to open the cart from the items list. The cart item count is shown next to it."
        )
        static let phoneCheckoutTitle = NSLocalizedString(
            "pointOfSaleDashboard.phone.checkoutTitle",
            value: "Checkout",
            comment: "Phone-only header title shown above the totals view during checkout."
        )
        static let phoneMenuExit = NSLocalizedString(
            "pointOfSaleDashboard.phone.menu.exit",
            value: "Exit POS",
            comment: "Phone-only overflow menu item to exit Point of Sale."
        )
        static let phoneMenuSettings = NSLocalizedString(
            "pointOfSaleDashboard.phone.menu.settings",
            value: "Settings",
            comment: "Phone-only overflow menu item to open Point of Sale settings."
        )
        static let phoneMenuOrders = NSLocalizedString(
            "pointOfSaleDashboard.phone.menu.orders",
            value: "Orders",
            comment: "Phone-only overflow menu item to open the historical orders view."
        )
        static let phoneMenuAccessibilityLabel = NSLocalizedString(
            "pointOfSaleDashboard.phone.menu.accessibilityLabel",
            value: "More options",
            comment: "VoiceOver label for the phone-only Point of Sale overflow menu button."
        )
        static let phoneMenuCreateCoupon = NSLocalizedString(
            "pointOfSaleDashboard.phone.menu.createCoupon",
            value: "Create coupon",
            comment: "Phone-only overflow menu item to create a new coupon, shown when the merchant is on the Coupons tab."
        )
    }
}


// Mark-as-paid confirmation now lives inside the right-pane NavigationStack via
// `POSNavigationDestinationMarkAsPaidView`, not as a modal modifier on the dashboard.
// The error-message-after-failure handling, the dismiss-vs-cancel binding rules, and the
// "auto-dismiss after success" workaround are all gone — the navigation push gives us the
// right semantics for free.

#if DEBUG

#Preview("Container loading state") {
    return NavigationStack {
        PointOfSaleDashboardView()
            .environment(POSPreviewHelpers.makePreviewAggregateModel())
            .environment(POSPreviewHelpers.makePreviewOrdersModel(state: .empty))
            .environmentObject(POSModalManager())
    }
}

#Preview("Content loading state") {
    let itemsController = PointOfSalePreviewItemsController()
    itemsController.itemsViewState = .init(containerState: .content, itemsStack: .init(root: .loading([]), itemStates: [:]))
    let posModel = POSPreviewHelpers.makePreviewAggregateModel(itemsController: itemsController)
    return NavigationStack {
        PointOfSaleDashboardView()
            .environment(posModel)
            .environment(POSPreviewHelpers.makePreviewOrdersModel(state: .empty))
            .environmentObject(POSModalManager())
    }
}

#endif
