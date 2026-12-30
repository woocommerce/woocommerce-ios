import Combine
import Foundation
import os
import Storage
import Yosemite
import Experiments
import WooFoundation
import enum Alamofire.AFError

private typealias SystemPlugin = Yosemite.SystemPlugin
private typealias PaymentGatewayAccount = Yosemite.PaymentGatewayAccount

/// Protocol for `CardPresentPaymentsOnboardingUseCase`.
/// Right now, only used for testing.
///
@MainActor
protocol CardPresentPaymentsOnboardingUseCaseProtocol {
    /// Current store onboarding state.
    ///
    var state: CardPresentPaymentOnboardingState { get }

    /// Store onboarding state publisher.
    ///
    var statePublisher: Published<CardPresentPaymentOnboardingState>.Publisher { get }

    /// Resynchronize the onboarding state.
    ///
    func refresh()

    /// Refresh the onboarding state unless a completed state is cached.
    ///
    func refreshIfNecessary()

    /// Update the onboarding state with the latest synced values.
    ///
    func updateState()

    /// Rechecks cached onboarding after a country or payment plugin change.
    ///
    func revalidateCachedState()

    /// Pending requirements can be skipped so the merchant can continue to collect payments.
    /// Eventually, these become overdue requirements, which can also be skipped (see `skipOverdueRequirements()`).
    ///
    func skipPendingRequirements()

    /// Overdue requirements can also be skipped so the merchant can continue to collect payments, understanding
    /// that some transactions may be declined until the requirement is resolved. This also skips any pending
    /// requirements, so the merchant only has to skip once even if the account reports the same item as both
    /// pending and overdue.
    ///
    func skipOverdueRequirements()

    func selectPlugin(_ selectedPlugin: CardPresentPaymentsPlugin)

    func clearPluginSelection()

    /// Sends the `installSitePlugin` action to the dispatcher
    ///
    func installCardPresentPlugin()

    /// Sends the `activateSitePlugin` action to the dispatcher
    ///
    func activateCardPresentPlugin()
}

@MainActor
final class CardPresentPaymentsOnboardingUseCase: CardPresentPaymentsOnboardingUseCaseProtocol, ObservableObject {
    let storageManager: StorageManagerType
    let stores: StoresManager
    let configurationLoader: CardPresentConfigurationLoader
    private let cardPresentPluginsDataProvider: CardPresentPluginsDataProvider
    private let cardPresentPaymentOnboardingStateCache: CardPresentPaymentOnboardingStateCache
    private let analytics: Analytics
    private var preferredPluginLocal: CardPresentPaymentsPlugin?
    private var wasCashOnDeliveryStepSkipped: Bool = false
    private var pendingRequirementsStepSkipped: Bool = false
    private var overdueRequirementsStepSkipped: Bool = false
    /// Whether the last gateway account sync failed. Account-based states can't be trusted until a sync succeeds.
    private var accountsSyncFailed: Bool = false

    @Published private(set) var state: CardPresentPaymentOnboardingState = .loading

    var statePublisher: Published<CardPresentPaymentOnboardingState>.Publisher {
        $state
    }
    private var cancellables: [AnyCancellable] = []

    init(
        storageManager: StorageManagerType = ServiceLocator.storageManager,
        stores: StoresManager = ServiceLocator.stores,
        cardPresentPaymentOnboardingStateCache: CardPresentPaymentOnboardingStateCache = CardPresentPaymentOnboardingStateCache.shared,
        analytics: Analytics = ServiceLocator.analytics
    ) {
        self.storageManager = storageManager
        self.stores = stores
        self.configurationLoader = .init()
        self.cardPresentPluginsDataProvider = .init(storageManager: storageManager, stores: stores, configurationLoader: configurationLoader)
        self.cardPresentPaymentOnboardingStateCache = cardPresentPaymentOnboardingStateCache
        self.analytics = analytics

        // Rely on cached value if there's any
        if let cachedValue = cardPresentPaymentOnboardingStateCache.value {
            state = cachedValue
        } else {
            updateState()
        }
    }

    func refresh() {
        if !state.isCompleted {
            state = .loading
        }
        refreshOnboardingState()
    }

    func skipPendingRequirements() {
        pendingRequirementsStepSkipped = true
        refresh()
    }

    func skipOverdueRequirements() {
        overdueRequirementsStepSkipped = true
        // An account with overdue requirements often has the same items listed as pending too (e.g. a payout
        // requirement moves from currently_due to past_due). Skip both so the merchant isn't asked to skip twice.
        pendingRequirementsStepSkipped = true
        refresh()
    }

    func forceRefresh() {
        state = .loading
        refreshOnboardingState()
    }

    func refreshIfNecessary() {
        if let cachedValue = cardPresentPaymentOnboardingStateCache.value,
           cachedValue.isCompleted {
            // A completed state is only cached after a successful account sync.
            accountsSyncFailed = false
            if cachedValue != state {
                state = cachedValue
            }
        } else {
            refresh()
        }
    }

    func installCardPresentPlugin() {
        guard let siteID else {
            return
        }
        // Only WCPay is currently supported, so we don't expose a different plugin option
        let pluginSlug = CardPresentPaymentsPlugin.wcPay.gatewayID

        let installPluginAction = SitePluginAction.installSitePlugin(siteID: siteID, slug: pluginSlug, onCompletion: { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.state = .loading
                switch result {
                case .success:
                    DDLogInfo("Success installing \(pluginSlug)")
                    self.refresh()
                case .failure(let error):
                    self.trackCardPresentPluginActionFailed(error, trigger: .notInstalled)
                    self.state = .genericError
                }
            }
        })
        stores.dispatch(installPluginAction)
    }

    func activateCardPresentPlugin() {
        guard let siteID else {
            return
        }
        // Only WCPay is currently supported, so we don't expose a different plugin option
        // The plugins API identifies a plugin by its actual path without the extension, and its directory can be renamed.
        let pluginName = cardPresentPluginsDataProvider.getWCPayPlugin().map { ($0.plugin as NSString).deletingPathExtension }
            ?? CardPresentPaymentsPlugin.wcPay.fileNameWithPathExtension

        let activatePluginAction = SitePluginAction.activateSitePlugin(siteID: siteID, pluginName: pluginName, onCompletion: { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.state = .loading
                switch result {
                case .success:
                    DDLogInfo("Success activating \(pluginName)")
                    self.refresh()
                case .failure(let error):
                    self.trackCardPresentPluginActionFailed(error, trigger: .notActivated)
                    self.state = .genericError
                }
            }
        })
        stores.dispatch(activatePluginAction)
    }

    private func refreshOnboardingState() {
        synchronizeStoreCountryAndPlugins { [weak self] in
            self?.updateAccounts(storeDataSynced: true)
        }
    }

    /// We need to sync payment gateway accounts to see if the payment gateway is set up correctly.
    /// But first we also need to prompt the CardPresentPaymentStore to use the right backend based on the active plugin.
    ///
    /// - Parameter storeDataSynced: Whether the store settings and plugins synced without errors before this call.
    ///
    func updateAccounts(storeDataSynced: Bool) {
        guard let siteID else {
            return
        }

        let gateways = storeDataSynced ? gatewaysWithAccountRoutes() : CardPresentPaymentsPlugin.allCases
        let paymentGatewayAccountsAction = CardPresentPaymentAction.loadAccounts(siteID: siteID, gateways: gateways) { [weak self] result in
            guard let self else {
                return
            }

            switch result {
            case .success:
                accountsSyncFailed = false
                updateState()
                CardPresentPaymentOnboardingStateCache.shared.update(state)
            case .failure(let error):
                accountsSyncFailed = true
                if isNetworkError(error) {
                    state = .noConnectionError
                } else if storeDataSynced {
                    // Account requests also fail when the payment plugins are missing or inactive,
                    // so plugin steps such as installation are still shown. Account checks return an error.
                    updateState()
                } else {
                    state = .genericError
                }
            }
        }
        stores.dispatch(paymentGatewayAccountsAction)
    }

    func updateState() {
        state = checkOnboardingState()
    }

    func revalidateCachedState() {
        let hadCompletedCache = cardPresentPaymentOnboardingStateCache.value?.isCompleted == true
        cardPresentPaymentOnboardingStateCache.invalidate()
        updateState()
        // Preserve the initial network check when onboarding has not already been cached.
        if hadCompletedCache && state.isCompleted {
            cardPresentPaymentOnboardingStateCache.update(state)
        }
    }

    func selectPlugin(_ selectedPlugin: CardPresentPaymentsPlugin) {
        assert(state.isSelectPlugin)

        preferredPluginLocal = selectedPlugin
        deferredSaveSelectedPluginWhenOnboardingComplete(selectedPlugin: selectedPlugin)

        updateState()
        CardPresentPaymentOnboardingStateCache.shared.update(self.state)
    }

    private func deferredSaveSelectedPluginWhenOnboardingComplete(selectedPlugin: CardPresentPaymentsPlugin) {
        $state.share().sink { [weak self] newState in
            if case .completed(let pluginState) = newState,
               pluginState.preferred == selectedPlugin {
                self?.savePreferredPlugin(selectedPlugin)
            }
        }
        .store(in: &cancellables)
    }

    func clearPluginSelection() {
        guard let siteID else {
            return
        }
        preferredPluginLocal = nil
        let action = AppSettingsAction.forgetPreferredInPersonPaymentGateway(siteID: siteID)
        stores.dispatch(action)

        var newState = checkOnboardingState()
        if case .selectPlugin = newState {
            newState = .selectPlugin(pluginSelectionWasCleared: true)
        }

        state = newState
    }
}

// MARK: - Internal state
//
private extension CardPresentPaymentsOnboardingUseCase {
    func synchronizeStoreCountryAndPlugins(completion: () -> Void) {
        guard let siteID else {
            completion()
            return
        }

        let group = DispatchGroup()
        // The system status completion is `@Sendable`, so it cannot mutate a captured `var`; the errors live behind a lock.
        let errors = OSAllocatedUnfairLock(initialState: [Error]())

        // We need to sync settings to check the store's country
        let settingsAction = SettingAction.synchronizeGeneralSiteSettings(siteID: siteID) { error in
            if let error {
                DDLogError("[CardPresentPaymentsOnboarding] Error syncing site settings: \(error)")
                errors.withLock { $0.append(error) }
            }
            group.leave()
        }
        group.enter()
        stores.dispatch(settingsAction)

        // We need to sync plugins to see which CPP-supporting plugins are installed, up to date, and active
        let systemPluginsAction = SystemStatusAction.synchronizeSystemInformation(siteID: siteID) { result in
            if case let .failure(error) = result {
                DDLogError("[CardPresentPaymentsOnboarding] Error syncing system plugins: \(error)")
                errors.withLock { $0.append(error) }
            }
            group.leave()
        }
        group.enter()
        stores.dispatch(systemPluginsAction)

        group.notify(queue: .main, execute: { [weak self] in
            guard let self else { return }
            let errors = errors.withLock { $0 }
            if errors.isNotEmpty,
               errors.contains(where: self.isNetworkError(_:)) {
                self.state = .noConnectionError
            } else {
                self.updateAccounts(storeDataSynced: errors.isEmpty)
            }
        })
    }

    /// Gateways whose account routes exist, based on freshly synced plugins.
    /// An inactive gateway plugin has no account route, so its account request would fail.
    ///
    func gatewaysWithAccountRoutes() -> [CardPresentPaymentsPlugin] {
        let status = cardPresentPluginsDataProvider.paymentPluginsInstalledAndActiveStatus(
            wcPay: cardPresentPluginsDataProvider.getWCPayPlugin(),
            stripe: cardPresentPluginsDataProvider.getStripePlugin()
        )
        switch status {
        case .onlyWCPayIsInstalledAndActive:
            return [.wcPay]
        case .onlyStripeIsInstalledAndActive:
            return [.stripe]
        case .bothAreInstalledAndActive, .noneAreInstalledAndActive:
            return CardPresentPaymentsPlugin.allCases
        }
    }

    func checkOnboardingState() -> CardPresentPaymentOnboardingState {
        guard storeCountryCode != .unknown else {
            DDLogError("[CardPresentPaymentsOnboarding] Couldn't determine country for store")
            return .genericError
        }
        checkIfCashOnDeliveryStepSkipped()

        let configuration = configurationLoader.configuration

        let wcPay = cardPresentPluginsDataProvider.getWCPayPlugin()
        let stripe = cardPresentPluginsDataProvider.getStripePlugin()

        // If isSupportedCountry is false, IPP is not supported in the country through any
        // payment gateway
        guard configuration.isSupportedCountry else {
            return .countryNotSupported(countryCode: storeCountryCode)
        }

        switch (wcPay, stripe) {
        case (.some(let wcPay), nil):
            return wcPayOnlyOnboardingState(plugin: wcPay)
        case (nil, .some(let stripe)):
            return stripeGatewayOnlyOnboardingState(plugin: stripe)
        case (.some(let wcPay), .some(let stripe)):
            return bothPluginsInstalledOnboardingState(wcPay: wcPay, stripe: stripe)
        case (nil, nil):
            return .pluginNotInstalled
        }
    }

    func bothPluginsInstalledOnboardingState(wcPay: SystemPlugin, stripe: SystemPlugin) -> CardPresentPaymentOnboardingState {
        switch (wcPay.active, stripe.active) {
        case (true, true):
            return bothPluginsInstalledAndActiveOnboardingState(wcPay: wcPay, stripe: stripe)
        case (true, false):
            return wcPayOnlyOnboardingState(plugin: wcPay)
        case (false, true):
            return stripeGatewayOnlyOnboardingState(plugin: stripe)
        case (false, false):
            return .pluginNotActivated(plugin: .wcPay)
        }
    }

    func bothPluginsInstalledAndActiveOnboardingState(wcPay: SystemPlugin, stripe: SystemPlugin) -> CardPresentPaymentOnboardingState {
        if preferredPluginLocal == nil {
            preferredPluginLocal = storedPreferredPlugin
        }

        if !isStripeSupportedInCountry {
            return wcPayOnlyOnboardingState(plugin: wcPay)
        }

        guard let preferredPlugin = preferredPluginLocal else {
            // Choosing between two active gateways needs their accounts.
            return accountsSyncFailed ? .genericError : .selectPlugin(pluginSelectionWasCleared: false)
        }

        let state = onboardingStateForPlugin(preferredPlugin, wcPay: wcPay, stripe: stripe)
        return augmentStateWithAvailablePlugins(state: state, available: [.wcPay, .stripe])
    }

    func onboardingStateForPlugin(_ plugin: CardPresentPaymentsPlugin, wcPay: SystemPlugin, stripe: SystemPlugin) -> CardPresentPaymentOnboardingState {
        switch plugin {
        case .wcPay:
            return wcPayOnlyOnboardingState(plugin: wcPay)
        case .stripe:
            return stripeGatewayOnlyOnboardingState(plugin: stripe)
        }
    }

    func wcPayOnlyOnboardingState(plugin: SystemPlugin) -> CardPresentPaymentOnboardingState {
        // Plugin checks
        guard cardPresentPluginsDataProvider.isWCPayVersionSupported(plugin: plugin)
        else {
            return .pluginUnsupportedVersion(plugin: .wcPay)
        }
        guard plugin.active else {
            return .pluginNotActivated(plugin: .wcPay)
        }

        // Account checks
        return accountChecks(plugin: .wcPay)
    }

    func stripeGatewayOnlyOnboardingState(plugin: SystemPlugin) -> CardPresentPaymentOnboardingState {
        guard isStripeSupportedInCountry else {
            guard storeCountryCode != .unknown else {
                DDLogError("[CardPresentPaymentsOnboarding] Couldn't determine country for store")
                return .genericError
            }
            return .countryNotSupportedStripe(plugin: .stripe, countryCode: storeCountryCode)
        }

        guard cardPresentPluginsDataProvider.isStripeVersionSupported(plugin: plugin)
        else {
            return .pluginUnsupportedVersion(plugin: .stripe)
        }
        guard plugin.active else {
            return .pluginNotActivated(plugin: .stripe)
        }

        return accountChecks(plugin: .stripe)
    }

    func accountChecks(plugin: CardPresentPaymentsPlugin) -> CardPresentPaymentOnboardingState {
        guard !accountsSyncFailed else {
            return .genericError
        }
        guard let account = getPaymentGatewayAccount(plugin: plugin) else {
            /// Active plugin but unable to fetch an account? Prompt the merchant to finish setting it up.
            return .pluginSetupNotCompleted(plugin: plugin)
        }
        guard isPaymentGatewaySetupCompleted(account: account) else {
            return .pluginSetupNotCompleted(plugin: plugin)
        }
        guard !isPluginInTestModeWithLiveStripeAccount(account: account) else {
            return .pluginInTestModeWithLiveStripeAccount(plugin: plugin)
        }
        guard !isStripeAccountUnderReview(account: account) else {
            return .stripeAccountUnderReview(plugin: plugin)
        }
        guard !shouldShowOverdueRequirements(account: account) else {
            logMissingRequirements(for: account)
            return .stripeAccountOverdueRequirement(plugin: plugin)
        }
        guard !shouldShowPendingRequirements(account: account) else {
            logMissingRequirements(for: account)
            return .stripeAccountPendingRequirement(plugin: plugin, deadline: account.currentDeadline)
        }
        guard !isStripeAccountRejected(account: account) else {
            return .stripeAccountRejected(plugin: plugin)
        }
        if shouldShowCashOnDeliveryStep {
            return .codPaymentGatewayNotSetUp(plugin: plugin)
        }
        guard accountStatusAllowedForCardPresentPayments(account: account) else {
            return .genericError
        }

        // If we've gotten this far, tell the Card Present Payment Store which account to use
        let setAccount = CardPresentPaymentAction.use(paymentGatewayAccount: account)
        stores.dispatch(setAccount)

        // Also reset the skipped pending/overdue requirements steps, so that they can be shown again in the next flow
        pendingRequirementsStepSkipped = false
        overdueRequirementsStepSkipped = false
        return .completed(plugin: CardPresentPaymentsPluginState(plugin: plugin))
    }

    func augmentStateWithAvailablePlugins(
        state: CardPresentPaymentOnboardingState,
        available: [CardPresentPaymentsPlugin]
    ) -> CardPresentPaymentOnboardingState {
        guard case .completed(let pluginState) = state else {
            return state
        }

        return .completed(plugin: .init(preferred: pluginState.preferred, available: available))
    }
}

// MARK: - Convenience methods
private extension CardPresentPaymentsOnboardingUseCase {
    var siteID: Int64? {
        stores.sessionManager.defaultStoreID
    }

    var storeCountryCode: CountryCode {
        let siteSettings = ServiceLocator.selectedSiteSettings.siteSettings
        let storeAddress = SiteAddress(siteSettings: siteSettings)
        return storeAddress.countryCode
    }

    var storedPreferredPlugin: CardPresentPaymentsPlugin? {
        guard let siteID else {
            return nil
        }

        var gatewayID: String?
        let action = AppSettingsAction.getPreferredInPersonPaymentGateway(siteID: siteID) {
            gatewayID = $0
        }
        stores.dispatch(action)
        return gatewayID.flatMap(CardPresentPaymentsPlugin.with(gatewayID:))
    }

    func savePreferredPlugin(_ plugin: CardPresentPaymentsPlugin) {
        guard let siteID else {
            return
        }
        let action = AppSettingsAction.setPreferredInPersonPaymentGateway(siteID: siteID, gateway: plugin.gatewayID)
        stores.dispatch(action)
    }

    var isStripeSupportedInCountry: Bool {
        configurationLoader.configuration.paymentGateways.contains(StripeAccount.gatewayID)
    }

    // Note: This counts on synchronizeStoreCountryAndPlugins having been called to get
    // the appropriate account for the site, be that Stripe or WCPay
    func getPaymentGatewayAccount(plugin: CardPresentPaymentsPlugin) -> PaymentGatewayAccount? {
        guard let siteID else {
            return nil
        }
        return storageManager.viewStorage
            .loadPaymentGatewayAccounts(siteID: siteID)
            .first(where: { $0.isCardPresentEligible && $0.gatewayID == plugin.gatewayID })?
            .toReadOnly()
    }

    func isPaymentGatewaySetupCompleted(account: PaymentGatewayAccount) -> Bool {
        account.wcpayStatus != .noAccount
    }

    func isPluginInTestModeWithLiveStripeAccount(account: PaymentGatewayAccount) -> Bool {
        account.isLive && account.isInTestMode
    }

    func isStripeAccountUnderReview(account: PaymentGatewayAccount) -> Bool {
        account.wcpayStatus == .restricted
            && !account.hasPendingRequirements
            && !account.hasOverdueRequirements
    }

    func isStripeAccountPendingRequirements(account: PaymentGatewayAccount) -> Bool {
        account.wcpayStatus == .restricted
            && account.hasPendingRequirements
            || account.wcpayStatus == .restrictedSoon
    }

    func shouldShowPendingRequirements(account: PaymentGatewayAccount) -> Bool {
        isStripeAccountPendingRequirements(account: account) && !pendingRequirementsStepSkipped
    }

    func isStripeAccountOverdueRequirements(account: PaymentGatewayAccount) -> Bool {
        account.wcpayStatus == .restricted && account.hasOverdueRequirements
    }

    func shouldShowOverdueRequirements(account: PaymentGatewayAccount) -> Bool {
        isStripeAccountOverdueRequirements(account: account) && !overdueRequirementsStepSkipped
    }

    func isStripeAccountRejected(account: PaymentGatewayAccount) -> Bool {
        account.wcpayStatus == .rejectedFraud
            || account.wcpayStatus == .rejectedListed
            || account.wcpayStatus == .rejectedTermsOfService
            || account.wcpayStatus == .rejectedOther
    }

    var shouldShowCashOnDeliveryStep: Bool {
        !isCashOnDeliverySetUp() && !wasCashOnDeliveryStepSkipped
    }

    func checkIfCashOnDeliveryStepSkipped() {
        guard let siteID else {
            return
        }

        let action = AppSettingsAction.getSkippedCashOnDeliveryOnboardingStep(siteID: siteID) { [weak self] skipped in
            self?.wasCashOnDeliveryStepSkipped = skipped
        }

        stores.dispatch(action)
    }

    func isCashOnDeliverySetUp() -> Bool {
        let gatewayID = PaymentGateway.Constants.cashOnDeliveryGatewayID
        guard let siteID,
              let codGateway = storageManager.viewStorage.loadPaymentGateway(siteID: siteID,
                                                                             gatewayID: gatewayID)?.toReadOnly()
        else {
            return false
        }

        return codGateway.enabled
    }

    func accountStatusAllowedForCardPresentPayments(account: PaymentGatewayAccount) -> Bool {
        account.wcpayStatus == .complete ||
        account.wcpayStatus == .enabled ||
        account.wcpayStatus == .restrictedSoon ||
        account.wcpayStatus == .pendingVerification ||
        (account.wcpayStatus == .restricted && (overdueRequirementsStepSkipped || pendingRequirementsStepSkipped))
    }

    func isNetworkError(_ error: Error) -> Bool {
        if error is AFError {
            return true
        } else {
            return (error as NSError).domain == NSURLErrorDomain
        }
    }
}

// MARK: - Analytics
private extension CardPresentPaymentsOnboardingUseCase {
    enum PluginFailureTrigger: String {
        case notInstalled = "plugin_install_tapped"
        case notActivated = "plugin_activate_tapped"
    }

    func trackCardPresentPluginActionFailed(_ error: Error, trigger: PluginFailureTrigger) {
        analytics.track(event: .InPersonPayments.cardPresentOnboardingCtaFailed(reason: trigger.rawValue,
                                                                                countryCode: storeCountryCode,
                                                                                error: error,
                                                                                gatewayID: preferredPluginLocal?.gatewayID))
    }

    func logMissingRequirements(for account: PaymentGatewayAccount) {
        let log = """
            ❌ Account has missing requirements:
            Gateway ID: \(account.gatewayID)
            Account status: \(account.status)
            WCPay status: \(account.wcpayStatus)
            Has pending requirements? \(account.hasPendingRequirements)
            Has overdue requirements? \(account.hasOverdueRequirements)
            Deadline: \(String(describing: account.currentDeadline))
            """
        DDLogError(log)
    }
}

// MARK: -

private extension PaymentGatewayAccount {
    var wcpayStatus: WCPayAccountStatusEnum {
        .init(rawValue: status)
    }
}
