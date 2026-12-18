import Combine
import Storage
import enum NetworkingCore.RequestAuthenticationMode

public class MockStoresManager: StoresManager {

    /// An object graph containing all the mocked data
    ///
    private let objectGraph: MockObjectGraph

    /// The Core Data Stack
    ///
    private let storageManager: StorageManagerType

    /// A derived stack we use for inserting data
    ///
    private lazy var derivedStorage = storageManager.viewStorage

    /// All of our action handlers
    private let appSettingsActionHandler: MockAppSettingsActionHandler
    private let announcementsActionHandler: MockAnnouncementsActionHandler
    private let notificationActionHandler: MockNotificationActionHandler
    private let notificationCountActionHandler: MockNotificationCountActionHandler
    private let orderActionHandler: MockOrderActionHandler
    private let orderStatusActionHandler: MockOrderStatusActionHandler
    private let orderNoteActionHandler: MockOrderNoteActionHandler
    private let productActionHandler: MockProductActionHandler
    private let productReviewActionHandler: MockProductReviewActionHandler
    private let productVariationActionHandler: MockProductVariationActionHandler
    private let refundActionHandler: MockRefundActionHandler
    private let settingActionHandler: MockSettingActionHandler
    private let shipmentActionHandler: MockShipmentActionHandler
    private let shippingLabelActionHandler: MockShippingLabelActionHandler
    private let statsV4ActionHandler: MockStatsActionV4Handler
    private let userActionHandler: MockUserActionHandler
    private let orderCardPresentPaymentEligibilityActionHandler: MockOrderCardPresentPaymentEligibilityActionHandler
    private let systemStatusActionHandler: MockSystemStatusActionHandler
    private let cardPresentPaymentActionHandler: MockCardPresentPaymentActionHandler
    private let paymentActionHandler: MockPaymentActionHandler
    private let siteActionHandler: MockSiteActionHandler
    private let googleAdsActionHandler: MockGoogleAdsActionHandler
    private let justInTimeMessageActionHandler: MockJustInTimeMessageActionHandler
    private let shippingMethodActionHandler: MockShippingMethodActionHandler
    private let shippingZoneActionHandler: MockShippingZoneActionHandler
    private let wooShippingActionHandler: MockWooShippingActionHandler
    private let couponActionHandler: MockCouponActionHandler
    private let supportChatActionHandler: MockSupportChatActionHandler



    init(objectGraph: MockObjectGraph, storageManager: any StorageManagerType & Sendable) {
        self.objectGraph = objectGraph
        self.storageManager = storageManager

        orderActionHandler = MockOrderActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        notificationCountActionHandler = MockNotificationCountActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        appSettingsActionHandler = MockAppSettingsActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        announcementsActionHandler = MockAnnouncementsActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        statsV4ActionHandler = MockStatsActionV4Handler(objectGraph: objectGraph, storageManager: storageManager)
        settingActionHandler = MockSettingActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        orderStatusActionHandler = MockOrderStatusActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        orderNoteActionHandler = MockOrderNoteActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        productActionHandler = MockProductActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        productVariationActionHandler = MockProductVariationActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        refundActionHandler = MockRefundActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        shippingLabelActionHandler = MockShippingLabelActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        shipmentActionHandler = MockShipmentActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        productReviewActionHandler = MockProductReviewActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        notificationActionHandler = MockNotificationActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        userActionHandler = MockUserActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        orderCardPresentPaymentEligibilityActionHandler = MockOrderCardPresentPaymentEligibilityActionHandler(
            objectGraph: objectGraph,
            storageManager: storageManager
        )
        systemStatusActionHandler = MockSystemStatusActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        cardPresentPaymentActionHandler = MockCardPresentPaymentActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        paymentActionHandler = MockPaymentActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        siteActionHandler = MockSiteActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        googleAdsActionHandler = MockGoogleAdsActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        justInTimeMessageActionHandler = MockJustInTimeMessageActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        shippingMethodActionHandler = MockShippingMethodActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        shippingZoneActionHandler = MockShippingZoneActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        wooShippingActionHandler = MockWooShippingActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        couponActionHandler = MockCouponActionHandler(objectGraph: objectGraph, storageManager: storageManager)
        supportChatActionHandler = MockSupportChatActionHandler(objectGraph: objectGraph, storageManager: storageManager)
    }

    /// Accessor for whether the user is logged in (spoiler: they always will be when mocking)
    ///
    public var isLoggedInPublisher: AnyPublisher<Bool, Never> {
        isLoggedInSubject.eraseToAnyPublisher()
    }

    /// The backing object for `isLoggedIn`
    ///
    private let isLoggedInSubject = CurrentValueSubject<Bool, Never>(true)

    /// A mock session manager that aligns with our mock object graph
    ///
    public private(set)
    lazy var sessionManager: SessionManagerProtocol = {
        return MockSessionManager(objectGraph: objectGraph)
    }()

    /// The current site ID
    ///
    public var siteID: AnyPublisher<Int64?, Never> {
        sessionManager.defaultStoreIDPublisher
    }

    public var site: AnyPublisher<Site?, Never> {
        sessionManager.defaultSitePublisher
    }

    public func dispatch(_ action: Action) {
        // We can choose which actions we want to handle and how we respond.
        switch action {
        case let action as OrderAction:
            orderActionHandler.handle(action: action)
        case let action as NotificationCountAction:
            notificationCountActionHandler.handle(action: action)
        case let action as AppSettingsAction:
            appSettingsActionHandler.handle(action: action)
        case let action as StatsActionV4:
            statsV4ActionHandler.handle(action: action)
        case let action as SettingAction:
            settingActionHandler.handle(action: action)
        case let action as OrderStatusAction:
            orderStatusActionHandler.handle(action: action)
        case let action as OrderNoteAction:
            orderNoteActionHandler.handle(action: action)
        case let action as ProductAction:
            productActionHandler.handle(action: action)
        case let action as ProductVariationAction:
            productVariationActionHandler.handle(action: action)
        case let action as RefundAction:
            refundActionHandler.handle(action: action)
        case let action as ShippingLabelAction:
            shippingLabelActionHandler.handle(action: action)
        case let action as ShipmentAction:
            shipmentActionHandler.handle(action: action)
        case let action as ProductReviewAction:
            productReviewActionHandler.handle(action: action)
        case let action as NotificationAction:
            notificationActionHandler.handle(action: action)
        case let action as UserAction:
            userActionHandler.handle(action: action)
        case let action as AnnouncementsAction:
            announcementsActionHandler.handle(action: action)
        case let action as OrderCardPresentPaymentEligibilityAction:
            orderCardPresentPaymentEligibilityActionHandler.handle(action: action)
        case let action as SystemStatusAction:
            systemStatusActionHandler.handle(action: action)
        case let action as CardPresentPaymentAction:
            cardPresentPaymentActionHandler.handle(action: action)
        case let action as PaymentAction:
            paymentActionHandler.handle(action: action)
        case let action as SiteAction:
            siteActionHandler.handle(action: action)
        case let action as GoogleAdsAction:
            googleAdsActionHandler.handle(action: action)
        case let action as JustInTimeMessageAction:
            justInTimeMessageActionHandler.handle(action: action)
        case let action as ShippingMethodAction:
            shippingMethodActionHandler.handle(action: action)
        case let action as ShippingZoneAction:
            shippingZoneActionHandler.handle(action: action)
        case let action as WooShippingAction:
            wooShippingActionHandler.handle(action: action)
        case let action as CouponAction:
            couponActionHandler.handle(action: action)
        case let action as SupportChatAction:
            supportChatActionHandler.handle(action: action)
        case let action as FeatureFlagAction:
            switch action {
            case let .isRemoteFeatureFlagEnabled(flag, defaultValue, _, completion):
                // The redesign shows placeholder cards, so screenshots keep the current ones until it ships.
                completion(flag == .analyticsCardsRedesign ? defaultValue : true)
            case let .loadRemoteFeatureFlagsInEffect(completion):
                completion(nil)
            }
        case let action as StoreOnboardingTasksAction:
            switch action {
            case let .loadOnboardingTasks(_, completion):
                // No onboarding tasks: the mocked store reads as fully set up, so the dashboard
                // onboarding card stays out of screenshots. Without this the dashboard's reload
                // dispatches an unhandled action and the mock asserts, crashing the app.
                completion(.success([]))
            }
        default:
            let message = "⚠️ [MockStoresManager] Unhandled action type: \(action.identifier) \(String(describing: action))"
            DDLogWarn(message)
            assertionFailure(message)
        }
    }

    public func dispatch(_ actions: [Action]) {
        actions.forEach(dispatch)
    }

    public func initializeAfterDependenciesAreInitialized() {
        /// Does nothing
    }

    public func removeDefaultStore() {
        /// Does nothing
    }

    @discardableResult
    public func authenticate(credentials: Credentials) -> StoresManager {
        return self
    }

    @discardableResult
    public func authenticate(credentials: Credentials,
                             cookieNonceAuthenticationEndpoints: CookieNonceAuthenticationEndpoints?) -> StoresManager {
        return self
    }

    @discardableResult
    public func deauthenticate() -> StoresManager {
        return self
    }

    @discardableResult
    public func synchronizeEntities(preservingSelectedSite: Bool = false, onCompletion: (() -> Void)?) -> StoresManager {
        if let siteID = sessionManager.defaultStoreID {
            Task {
                await synchronizeGeneralSiteSettings(siteID: siteID)
                await synchronizeSystemPlugins(siteID: siteID)
                await loadPaymentGatewayAccounts(siteID: siteID)
                await MainActor.run {
                    onCompletion?()
                }
            }
        } else {
            onCompletion?()
        }
        return self
    }

    public func updateDefaultStore(storeID: Int64) {
        // Does nothing
    }

    public var isAuthenticated: Bool {
        true
    }

    public var isAuthenticatedWithoutWPCom: Bool {
        false
    }

    public var requestAuthenticationMode: RequestAuthenticationMode? {
        .jetpackTunnel
    }

    public var needsDefaultStore: Bool {
        sessionManager.defaultStoreID == nil
    }

    public var needsDefaultStorePublisher: AnyPublisher<Bool, Never> {
        sessionManager.defaultStoreIDPublisher
            .map { $0 == nil }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    public func updateDefaultRoles(_ roles: [User.Role]) {
        // No op
    }

    public func updateDefaultStore(_ site: Site) {
        sessionManager.defaultSite = site
    }

    public func listenToApplicationPasswordGenerationFailureNotification() {
        // no-op
    }

    public func listenToWPCOMInvalidWPCOMTokenNotification() {
        // no-op
    }

    public func listenToUnknownBlogNotification() {
        // no-op
    }

    public func shouldAuthenticateAdminPage(for site: Site) -> Bool {
        return false
    }

    public var posCatalogSyncCoordinator: (any POSCatalogSyncCoordinatorProtocol)? {
        nil
    }

    public var posCatalogEligibilityChecker: POSLocalCatalogEligibilityServiceProtocol? {
        get { nil }
        set { }
    }
}

private extension MockStoresManager {
    func synchronizeGeneralSiteSettings(siteID: Int64) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let action = SettingAction.synchronizeGeneralSiteSettings(siteID: siteID) { _ in
                continuation.resume(returning: ())
            }
            dispatch(action)
        }
    }

    func synchronizeSystemPlugins(siteID: Int64) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let action = SystemStatusAction.synchronizeSystemInformation(siteID: siteID) { _ in
                continuation.resume(returning: ())
            }
            dispatch(action)
        }
    }

    func loadPaymentGatewayAccounts(siteID: Int64) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let action = CardPresentPaymentAction.loadAccounts(siteID: siteID) { _ in
                continuation.resume(returning: ())
            }
            dispatch(action)
        }
    }
}
