import UIKit
import Experiments
import Yosemite
import enum PointOfSale.POSLockStateKey

@MainActor
final class POSContainment {
    private(set) var presentationGeneration = UUID()

    private unowned let host: UIViewController
    private let stores: StoresManager
    private let featureFlags: FeatureFlagService
    private let userDefaults: UserDefaults
    private let coordinator: () -> POSTabCoordinator?

    private var isLaunchReopenPending = true
    private var isWaitingForDismissal = false
    private var launchWork: [() -> Void] = []
    private let launchCover = UIView()

    init(host: UIViewController,
         stores: StoresManager,
         featureFlags: FeatureFlagService,
         userDefaults: UserDefaults,
         coordinator: @escaping () -> POSTabCoordinator?) {
        self.host = host
        self.stores = stores
        self.featureFlags = featureFlags
        self.userDefaults = userDefaults
        self.coordinator = coordinator
    }

    static var blocksExternalRoutes: Bool {
        AppDelegate.shared.tabBarController?.posContainment.blocksExit ?? hasSavedReopen()
    }

    // Authentication and local survey presentations do not go through the POS exit flow.
    static var blocksUnconfirmedRoutes: Bool {
        if let pos = AppDelegate.shared.tabBarController?.presentedViewController as? POSHostingController {
            return pos.accessContext?.canExitWithoutApproval != true
        }
        return blocksExternalRoutes
    }

    var blocksExit: Bool {
        if let pos = host.presentedViewController as? POSHostingController {
            return pos.accessContext.map { !$0.canRequestExit } ?? featureFlags.isFeatureFlagEnabled(.pointOfSaleRoles)
        }
        return needsLaunchReopen
    }

    func openPOS(entryPoint: POSAnalyticsEntryPoint) {
        if needsLaunchReopen {
            reopenIfNeeded()
        } else {
            present(entryPoint: entryPoint)
        }
    }

    func updateLaunchCover() {
        guard needsLaunchReopen else {
            launchCover.removeFromSuperview()
            return
        }
        launchCover.frame = host.view.bounds
        launchCover.backgroundColor = .systemBackground
        launchCover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        launchCover.accessibilityViewIsModal = true
        host.view.addSubview(launchCover)
    }

    func reopenIfNeeded() {
        guard needsLaunchReopen else {
            if !(host.presentedViewController is POSHostingController) {
                launchCover.removeFromSuperview()
            }
            runLaunchWork()
            return
        }
        guard host.viewIfLoaded?.window != nil, !isWaitingForDismissal,
              stores.sessionManager.defaultStoreID != nil, coordinator() != nil else { return }
        if let presented = host.presentedViewController {
            dismissBeforeReopen(presented)
            return
        }
        present(entryPoint: .autoReopen)
        if host.presentedViewController is POSHostingController {
            runLaunchWork()
        }
    }

    @discardableResult
    func afterLaunchReopen(_ work: @escaping () -> Void) -> Bool {
        guard needsLaunchReopen else {
            work()
            return false
        }
        launchWork.append(work)
        return true
    }

    func discardLaunchWork() {
        launchWork = []
    }

    func dismissPresentation(animated: Bool, then action: @escaping () -> Void) {
        guard !blocksExit else { return }
        guard let pos = host.presentedViewController as? POSHostingController else {
            return dismissCurrentPresentation(animated: animated, then: action)
        }
        guard pos.presentedViewController == nil, !pos.isBeingDismissed else { return }
        pos.accessContext?.confirmExit { [weak self, weak pos] in
            guard let self, let pos, host.presentedViewController === pos, !blocksExit else { return }
            dismissCurrentPresentation(animated: animated, then: action)
        }
    }

    func leavePOS(then action: @escaping () -> Void) {
        guard host.presentedViewController is POSHostingController else {
            return action()
        }
        dismissPresentation(animated: false, then: action)
    }
}

private extension POSContainment {
    func dismissCurrentPresentation(animated: Bool, then action: @escaping () -> Void) {
        let generation = presentationGeneration
        let pos = host.presentedViewController as? POSHostingController
        host.dismiss(animated: animated) { [weak self] in
            pos?.finishIfDismissed()
            guard self?.presentationGeneration == generation else { return }
            action()
        }
    }

    var needsLaunchReopen: Bool {
        isLaunchReopenPending && Self.hasSavedReopen(stores: stores, featureFlags: featureFlags, userDefaults: userDefaults)
    }

    static func hasSavedReopen(stores: StoresManager = ServiceLocator.stores,
                               featureFlags: FeatureFlagService = ServiceLocator.featureFlagService,
                               userDefaults: UserDefaults = .standard) -> Bool {
        guard featureFlags.isFeatureFlagEnabled(.pointOfSaleRoles),
              let siteID = stores.sessionManager.defaultStoreID else { return false }
        return userDefaults.bool(forKey: POSLockStateKey.key(for: siteID))
    }

    func present(entryPoint: POSAnalyticsEntryPoint) {
        guard stores.sessionManager.defaultStoreID != nil, let coordinator = coordinator() else { return }
        presentationGeneration = UUID()
        coordinator.openPOS(entryPoint: entryPoint)
        if host.presentedViewController is POSHostingController {
            isLaunchReopenPending = false
        }
    }

    func dismissBeforeReopen(_ presented: UIViewController) {
        isWaitingForDismissal = true
        let resume = { [weak self] in
            self?.isWaitingForDismissal = false
            self?.reopenIfNeeded()
        }
        if presented.isBeingPresented || presented.isBeingDismissed,
           let transition = presented.transitionCoordinator,
           transition.animate(alongsideTransition: nil, completion: { _ in resume() }) {
            return
        }
        host.dismiss(animated: false, completion: resume)
    }

    func runLaunchWork() {
        let work = launchWork
        launchWork = []
        work.forEach { $0() }
    }
}
