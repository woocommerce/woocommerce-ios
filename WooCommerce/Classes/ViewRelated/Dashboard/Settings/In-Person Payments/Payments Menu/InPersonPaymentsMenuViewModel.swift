import Experiments
import Foundation
import SwiftUI
import Yosemite
import WooFoundation
import Combine

@MainActor
final class InPersonPaymentsMenuViewModel: ObservableObject {
    @Published private(set) var shouldShowTapToPaySection: Bool = true
    @Published private(set) var shouldShowCardReaderSection: Bool = true
    @Published private(set) var shouldShowPaymentOptionsSection: Bool = false
    @Published private(set) var shouldShowPayoutSummary: Bool = false
    @Published private(set) var setUpTryOutTapToPayRowTitle: String = Localization.setUpTapToPayOnIPhoneRowTitle
    @Published private(set) var shouldBadgeTapToPayOnIPhone: Bool = false
    @Published private(set) var shouldDisableManageCardReaders: Bool = true
    @Published var backgroundOnboardingInProgress: Bool = false
    @Published private(set) var cardPresentPaymentsOnboardingNotice: PermanentNotice?
    @Published var shouldShowOnboarding: Bool = false
    @Published private(set) var shouldShowManagePaymentGatewaysRow: Bool = false
    @Published var presentManagePaymentGateways: Bool = false
    @Published private(set) var selectedPaymentGatewayName: String?
    @Published private(set) var selectedPaymentGatewayPlugin: CardPresentPaymentsPlugin?
    @Published var presentSetUpTryOutTapToPay: Bool = false
    @Published var presentAboutTapToPay: Bool = false
    @Published var presentPurchaseCardReader: Bool = false
    @Published var presentManageCardReaders: Bool = false
    @Published var presentCardReaderManuals: Bool = false
    @Published var safariSheetURL: URL? = nil
    @Published var presentSupport: Bool = false
    @Published var payoutViewModel: WooPaymentsPayoutsOverviewViewModel? = nil
    @Published var isLoadingPayoutSummary: Bool = false

    var shouldAlwaysHideSetUpButtonOnAboutTapToPay: Bool = false

    let siteID: Int64

    var payInPersonToggleViewModel: InPersonPaymentsCashOnDeliveryToggleRowViewModelProtocol

    private(set) var paymentMethodsViewModel: PaymentMethodsViewModel?

    struct Dependencies {
        let cardPresentPaymentsConfiguration: CardPresentPaymentsConfiguration
        let onboardingUseCase: CardPresentPaymentsOnboardingUseCaseProtocol
        let cardReaderSupportDeterminer: CardReaderSupportDetermining
        let tapToPayBadgePromotionChecker: TapToPayBadgePromotionChecker
        let wooPaymentsPayoutService: WooPaymentsPayoutServiceProtocol?
        let analytics: Analytics
        let systemStatusService: SystemStatusServiceProtocol
        let pluginsService: PluginsServiceProtocol
        let noticePresenter: NoticePresenter
        let featureFlagService: FeatureFlagService
        let stores: StoresManager
        let siteSettings: SelectedSiteSettingsProtocol

        @MainActor
        init(cardPresentPaymentsConfiguration: CardPresentPaymentsConfiguration,
             onboardingUseCase: CardPresentPaymentsOnboardingUseCaseProtocol,
             cardReaderSupportDeterminer: CardReaderSupportDetermining,
             tapToPayBadgePromotionChecker: TapToPayBadgePromotionChecker? = nil,
             wooPaymentsPayoutService: WooPaymentsPayoutServiceProtocol?,
             systemStatusService: SystemStatusServiceProtocol = SystemStatusService(stores: ServiceLocator.stores),
             pluginsService: PluginsServiceProtocol = PluginsService(storageManager: ServiceLocator.storageManager),
             analytics: Analytics = ServiceLocator.analytics,
             noticePresenter: NoticePresenter = ServiceLocator.noticePresenter,
             featureFlagService: FeatureFlagService = ServiceLocator.featureFlagService,
             stores: StoresManager = ServiceLocator.stores,
             siteSettings: SelectedSiteSettingsProtocol = ServiceLocator.selectedSiteSettings) {
            self.cardPresentPaymentsConfiguration = cardPresentPaymentsConfiguration
            self.onboardingUseCase = onboardingUseCase
            self.cardReaderSupportDeterminer = cardReaderSupportDeterminer
            self.tapToPayBadgePromotionChecker = tapToPayBadgePromotionChecker ?? TapToPayBadgePromotionChecker()
            self.wooPaymentsPayoutService = wooPaymentsPayoutService
            self.systemStatusService = systemStatusService
            self.pluginsService = pluginsService
            self.analytics = analytics
            self.noticePresenter = noticePresenter
            self.featureFlagService = featureFlagService
            self.stores = stores
            self.siteSettings = siteSettings
        }
    }

    private let dependencies: Dependencies
    let countryRecovery: CardPresentPaymentCountryRecovery
    @Published private(set) var cardPresentPaymentsConfiguration: CardPresentPaymentsConfiguration

    var onboardingUseCase: CardPresentPaymentsOnboardingUseCaseProtocol {
        dependencies.onboardingUseCase
    }

    private var analytics: Analytics {
        dependencies.analytics
    }

    private var cancellables: Set<AnyCancellable> = []

    private var isSetupNoticeDismissed = false
    private var isOnboardingCompleted = false
    private var lastKnownPaymentPlugins: TapToPayBadgePromotionChecker.PaymentPlugins?

    init(siteID: Int64,
         dependencies: Dependencies,
         payInPersonToggleViewModel: InPersonPaymentsCashOnDeliveryToggleRowViewModelProtocol = InPersonPaymentsCashOnDeliveryToggleRowViewModel()) {
        self.siteID = siteID
        self.dependencies = dependencies
        self.payInPersonToggleViewModel = payInPersonToggleViewModel
        countryRecovery = CardPresentPaymentCountryRecovery(siteID: siteID,
                                                            configuration: dependencies.cardPresentPaymentsConfiguration,
                                                            stores: dependencies.stores,
                                                            settings: dependencies.siteSettings)
        cardPresentPaymentsConfiguration = countryRecovery.configuration
        dependencies.stores.dispatch(AppSettingsAction.getInPersonPaymentsSetupNoticeDismissed(siteID: siteID) { [weak self] isDismissed in
            self?.isSetupNoticeDismissed = isDismissed
        })
        countryRecovery.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        countryRecovery.$configuration.dropFirst().sink { [weak self] configuration in
            guard let self else { return }
            cardPresentPaymentsConfiguration = configuration
            onboardingUseCase.revalidateCachedState()
            // Apply the new state immediately, before the debounced observation.
            refreshOnboarding(paymentPlugins: dependencies.tapToPayBadgePromotionChecker.paymentPlugins)
            runCardPresentPaymentsOnboardingIfPossible()
            updateCardReadersSection()
            Task { @MainActor in await self.updateTapToPaySection() }
        }.store(in: &cancellables)
        observeOnboardingChanges()
        runCardPresentPaymentsOnboardingIfPossible()

        dependencies.tapToPayBadgePromotionChecker.$shouldShowTapToPayBadges
            .share()
            .assign(to: &$shouldBadgeTapToPayOnIPhone)

        Task { @MainActor in
            _ = try? await dependencies.systemStatusService.synchronizeSystemInformation(siteID: siteID)
            await updateOutputProperties()
            InPersonPaymentsMenuViewController().createUserActivity().becomeCurrent()
        }
    }

    private func updateOutputProperties() async {
        payInPersonToggleViewModel.refreshState()
        updateCardReadersSection()
        await updateTapToPaySection()
        await refreshPayoutSummary()
    }

    private func refreshPayoutSummary() async {
        guard let payoutService = dependencies.wooPaymentsPayoutService,
              dependencies.pluginsService.loadPluginInStorage(siteID: siteID, plugin: .wooPayments, isActive: nil) != nil else {
            shouldShowPayoutSummary = false
            return
        }

        shouldShowPayoutSummary = true

        do {
            if payoutViewModel == nil {
                isLoadingPayoutSummary = true
            }
            let payoutCurrencyViewModels = try await payoutService.fetchPayoutsOverview().map({
                WooPaymentsPayoutsCurrencyOverviewViewModel(overview: $0)
            })
            isLoadingPayoutSummary = false
            payoutViewModel = WooPaymentsPayoutsOverviewViewModel(currencyViewModels: payoutCurrencyViewModels)
        } catch {
            shouldShowPayoutSummary = false
            isLoadingPayoutSummary = false
            analytics.track(event: .PayoutSummary.payoutSummaryError(error: error))
        }
    }

    func onAppear() async {
        countryRecovery.recoverIfNeeded()
        runCardPresentPaymentsOnboardingIfPossible()
        await updateOutputProperties()
    }

    func setUpTryOutTapToPayTapped() {
        presentSetUpTryOutTapToPay = true
        analytics.track(.setUpTryOutTapToPayOnIPhoneTapped)
    }

    func aboutTapToPayTapped() {
        presentAboutTapToPay = true
        analytics.track(.aboutTapToPayOnIPhoneTapped)
    }

    func purchaseCardReaderTapped() {
        presentPurchaseCardReader = true
        analytics.track(.paymentsMenuOrderCardReaderTapped)
    }

    func manageCardReadersTapped() {
        if isOnboardingCompleted {
            presentManageCardReaders = true
        } else if !shouldDisableManageCardReaders {
            shouldShowOnboarding = true
        }
        analytics.track(.paymentsMenuManageCardReadersTapped)
    }

    func cardReaderManualsTapped() {
        presentCardReaderManuals = true
        analytics.track(.paymentsMenuCardReadersManualsTapped)
    }

    func managePaymentGatewaysTapped() {
        presentManagePaymentGateways = true
        analytics.track(.paymentsMenuPaymentProviderTapped)
    }

    func preferredPluginSelected(plugin: CardPresentPaymentsPlugin) {
        dependencies.onboardingUseCase.clearPluginSelection()
        dependencies.onboardingUseCase.selectPlugin(plugin)
        presentManagePaymentGateways = false
    }

    lazy var purchaseCardReaderWebViewModel: PurchaseCardReaderWebViewViewModel = {
        PurchaseCardReaderWebViewViewModel(
            configuration: cardPresentPaymentsConfiguration,
            utmProvider: WooCommerceComUTMProvider(
                campaign: Constants.utmCampaign,
                source: Constants.utmSource,
                content: nil,
                siteID: siteID),
            onDismiss: {})
    }()

    lazy var onboardingViewModel: CardPresentPaymentsOnboardingViewModel = {
        let onboardingViewModel = CardPresentPaymentsOnboardingViewModel(useCase: onboardingUseCase)
        onboardingViewModel.showURL = { [weak self] url in
            self?.safariSheetURL = url
        }
        onboardingViewModel.showSupport = { [weak self] in
            self?.presentSupport = true
        }
        return onboardingViewModel
    }()
}

// MARK: - Background onboarding
private extension InPersonPaymentsMenuViewModel {
    func observeOnboardingChanges() {
        onboardingUseCase.statePublisher
            .removeDuplicates()
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .combineLatest(dependencies.tapToPayBadgePromotionChecker.$paymentPlugins)
            .sink { [weak self] _, paymentPlugins in
                self?.refreshOnboarding(paymentPlugins: paymentPlugins)
            }.store(in: &cancellables)
    }

    func runCardPresentPaymentsOnboardingIfPossible() {
        guard cardPresentPaymentsConfiguration.isSupportedCountry else {
            cardPresentPaymentsOnboardingNotice = nil
            backgroundOnboardingInProgress = false
            shouldShowOnboarding = false
            updateForIncompleteOnboarding(selectedPlugin: nil)
            payInPersonToggleViewModel.selectedPlugin = nil
            return
        }

        onboardingUseCase.refreshIfNecessary()
    }

    func refreshOnboarding(paymentPlugins: TapToPayBadgePromotionChecker.PaymentPlugins?) {
        guard cardPresentPaymentsConfiguration.isSupportedCountry else { return }
        let noPaymentPlugins = paymentPlugins == .absent(siteID)
        // A reinstalled plugin can still have an account from its previous installation in storage.
        switch onboardingUseCase.state {
        case .pluginNotInstalled where paymentPlugins == .installed(siteID):
            onboardingUseCase.refresh()
        case .loading, .noConnectionError, .countryNotSupported, .pluginNotInstalled:
            break
        case .genericError where lastKnownPaymentPlugins != .installed(siteID):
            break
        default:
            if noPaymentPlugins {
                onboardingUseCase.revalidateCachedState()
            }
        }
        lastKnownPaymentPlugins = paymentPlugins ?? lastKnownPaymentPlugins
        let state = onboardingUseCase.state
        guard state != .loading else {
            if !noPaymentPlugins, !isOnboardingCompleted {
                shouldDisableManageCardReaders = true
                if cardPresentPaymentsOnboardingNotice?.dismissHandler != nil {
                    cardPresentPaymentsOnboardingNotice = onboardingNotice
                }
            }
            backgroundOnboardingInProgress = true
            return
        }

        switch state {
        case let .completed(newPluginState):
            cardPresentPaymentsOnboardingNotice = nil
            shouldShowOnboarding = false
            updateManagePaymentGatewaysRow(pluginState: newPluginState)
            shouldDisableManageCardReaders = false
            isOnboardingCompleted = true
        case .selectPlugin(true):
            // Selected plugin was cleared manually (e.g by tapping in this view on the plugin selection row)
            // No need to show the onboarding notice in this case.
            updateForIncompleteOnboarding(selectedPlugin: nil)
        case .pluginUnsupportedVersion(plugin: let plugin),
                .pluginNotActivated(plugin: let plugin),
                .pluginSetupNotCompleted(plugin: let plugin),
                .pluginInTestModeWithLiveStripeAccount(plugin: let plugin),
                .stripeAccountUnderReview(plugin: let plugin),
                .stripeAccountOverdueRequirement(plugin: let plugin),
                .stripeAccountRejected(plugin: let plugin),
                .codPaymentGatewayNotSetUp(plugin: let plugin),
                .stripeAccountPendingRequirement(plugin: let plugin, deadline: _),
                .countryNotSupportedStripe(plugin: let plugin, countryCode: _):
            updateForIncompleteOnboarding(selectedPlugin: plugin)
            cardPresentPaymentsOnboardingNotice = onboardingNotice
        case .pluginNotInstalled where noPaymentPlugins:
            updateForIncompleteOnboarding(selectedPlugin: nil)
            if isSetupNoticeDismissed {
                hideDismissedSetupNotice()
            } else {
                cardPresentPaymentsOnboardingNotice = dismissibleOnboardingNotice
            }
        default:
            updateForIncompleteOnboarding(selectedPlugin: nil)
            cardPresentPaymentsOnboardingNotice = onboardingNotice
            break
        }
        updatePayInPersonToggleSelectedPlugin(from: state)

        backgroundOnboardingInProgress = false
    }

    func updateManagePaymentGatewaysRow(pluginState: CardPresentPaymentsPluginState) {
        let shouldShow = pluginState.available.count > 1
        shouldShowManagePaymentGatewaysRow = shouldShow
        shouldShowPaymentOptionsSection = shouldShow
        selectedPaymentGatewayName = pluginState.preferred.pluginName
        selectedPaymentGatewayPlugin = pluginState.preferred
    }

    func updateForIncompleteOnboarding(selectedPlugin plugin: CardPresentPaymentsPlugin?) {
        shouldShowPaymentOptionsSection = false
        shouldShowManagePaymentGatewaysRow = false
        shouldDisableManageCardReaders = true
        isOnboardingCompleted = false
        selectedPaymentGatewayName = plugin?.pluginName
        selectedPaymentGatewayPlugin = plugin
    }

    func updatePayInPersonToggleSelectedPlugin(from state: CardPresentPaymentOnboardingState) {
        switch state {
        case let .completed(pluginState):
            payInPersonToggleViewModel.selectedPlugin = pluginState.preferred
        case let .codPaymentGatewayNotSetUp(plugin):
            payInPersonToggleViewModel.selectedPlugin = plugin
        default:
            payInPersonToggleViewModel.selectedPlugin = nil
        }
    }

    var onboardingNotice: PermanentNotice {
        PermanentNotice(
            message: Localization.inPersonPaymentsSetupNotFinishedNotice,
            callToActionTitle: Localization.inPersonPaymentsSetupNotFinishedNoticeButtonTitle,
            callToActionHandler: { [weak self] in
                self?.analytics.track(.paymentsMenuOnboardingErrorTapped)
                self?.shouldShowOnboarding = true
            })
    }

    var dismissibleOnboardingNotice: PermanentNotice {
        var notice = onboardingNotice
        notice.dismissHandler = { [weak self] in
            self?.dismissSetupNotice()
        }
        return notice
    }

    func dismissSetupNotice() {
        guard dependencies.tapToPayBadgePromotionChecker.paymentPlugins == .absent(siteID),
              cardPresentPaymentsOnboardingNotice?.dismissHandler != nil else { return }
        let action = AppSettingsAction.setInPersonPaymentsSetupNoticeDismissed(siteID: siteID) { [weak self] result in
            guard let self, case .success = result else {
                return
            }
            isSetupNoticeDismissed = true
            if dependencies.tapToPayBadgePromotionChecker.paymentPlugins == .absent(siteID),
               cardPresentPaymentsOnboardingNotice?.dismissHandler != nil {
                hideDismissedSetupNotice()
            }
            dependencies.tapToPayBadgePromotionChecker.refreshBadgeVisibility()
        }
        dependencies.stores.dispatch(action)
    }

    func hideDismissedSetupNotice() {
        cardPresentPaymentsOnboardingNotice = nil
        shouldDisableManageCardReaders = false
    }
}

// MARK: - Card Reader visibility

private extension InPersonPaymentsMenuViewModel {
    func updateCardReadersSection() {
        shouldShowCardReaderSection = isEligibleForCardPresentPayments
    }

    var isEligibleForCardPresentPayments: Bool {
        cardPresentPaymentsConfiguration.isSupportedCountry
    }
}

// MARK: - Tap to Pay visibility

private extension InPersonPaymentsMenuViewModel {
    func updateTapToPaySection() async {
        let deviceSupportsTapToPay = await dependencies.cardReaderSupportDeterminer.deviceSupportsTapToPayReader()

        shouldShowTapToPaySection = isEligibleForCardPresentPayments &&
            countryEnabledForTapToPay &&
            deviceSupportsTapToPay

        await updateSetUpTryTapToPay()
    }

    var countryEnabledForTapToPay: Bool {
        cardPresentPaymentsConfiguration.supportedReaders.contains(.tapToPay)
    }

    func updateSetUpTryTapToPay() async {
        let tapToPayWasPreviouslyUsed = await dependencies.cardReaderSupportDeterminer.hasPreviousTapToPayUsage()

        setUpTryOutTapToPayRowTitle = tapToPayWasPreviouslyUsed ? Localization.tryOutTapToPayOnIPhoneRowTitle : Localization.setUpTapToPayOnIPhoneRowTitle
        shouldAlwaysHideSetUpButtonOnAboutTapToPay = tapToPayWasPreviouslyUsed
    }
}

// MARK: - Deeplink navigation
extension InPersonPaymentsMenuViewModel: @MainActor DeepLinkNavigator {
    func navigate(to destination: any DeepLinkDestinationProtocol) {
        guard let paymentsDestination = destination as? PaymentsMenuDestination else {
            return
        }
        switch paymentsDestination {
        case .tapToPay:
            presentSetUpTryOutTapToPay = true
        case .aboutTapToPay:
            presentAboutTapToPay = true
        }
    }
}

enum CollectPaymentNavigationDestination {
    case paymentMethods
}

private enum Constants {
    static let utmCampaign = "payments_menu_item"
    static let utmSource = "payments_menu"
}

private extension InPersonPaymentsMenuViewModel {
    enum Localization {
        static let setUpTapToPayOnIPhoneRowTitle = NSLocalizedString(
            "Set Up Tap to Pay on iPhone",
            comment: "Navigates to the Tap to Pay on iPhone set up flow. The full name is expected by Apple. " +
            "The destination screen also allows for a test payment, after set up.")

        static let tryOutTapToPayOnIPhoneRowTitle = NSLocalizedString(
            "Try Out Tap to Pay on iPhone",
            comment: "Navigates to the Tap to Pay on iPhone set up flow, after set up has been completed, when it " +
            "primarily allows for a test payment. The full name is expected by Apple.")

        static let inPersonPaymentsSetupNotFinishedNotice = NSLocalizedString(
            "menu.payments.inPersonPayments.setup.incomplete.notice.title",
            value: "In-Person Payments setup is incomplete.",
            comment: "Shows a notice pointing out that the user didn't finish the In-Person Payments setup, so some functionalities are disabled."
        )

        static let inPersonPaymentsSetupNotFinishedNoticeButtonTitle = NSLocalizedString(
            "menu.payments.inPersonPayments.setup.incomplete.notice.button.title",
            value: "Continue setup",
            comment: "Call to Action to finish the setup of In-Person Payments in the Menu"
        )
        static let orderCreated = NSLocalizedString(
            "menu.payments.inPersonPayments.collectPayment.notice.orderCreated",
            value: "🎉 Order created",
            comment: "Notice text after creating an order from In-Person Payments in the Menu"
        )
        static let orderCompleted = NSLocalizedString(
            "menu.payments.inPersonPayments.collectPayment.notice.orderCompleted",
            value: "🎉 Order completed",
            comment: "Notice text after completing a payment order from In-Person Payments in the Menu"
        )
    }
}
