import SwiftUI
import WooFoundationCore
import WooFoundation
import Yosemite
import protocol Experiments.FeatureFlagService
import enum Experiments.FeatureFlag
import protocol Storage.StorageManagerType
import protocol PointOfSale.POSDependencyProviding
import protocol PointOfSale.POSAnalyticsProviding
import protocol PointOfSale.POSCurrencySettingsProviding
import protocol PointOfSale.POSFeatureFlagProviding
import protocol PointOfSale.POSConnectivityProviding
import protocol PointOfSale.POSExternalNavigationProviding
import protocol PointOfSale.POSExternalViewProviding
import protocol PointOfSale.POSPINRecoveryProviding
import struct PointOfSale.POSAuthenticatedStorePage

final class POSServiceLocatorAdaptor: POSDependencyProviding {
    private let entryPoint: POSAnalyticsEntryPoint

    init(entryPoint: POSAnalyticsEntryPoint) {
        self.entryPoint = entryPoint
    }

    var analytics: POSAnalyticsProviding {
        POSAnalyticsAdaptor(entryPoint: entryPoint)
    }

    var currency: POSCurrencySettingsProviding {
        POSCurrencySettingsAdaptor()
    }

    var featureFlags: POSFeatureFlagProviding {
        POSFeatureFlagAdaptor()
    }

    var connectivity: POSConnectivityProviding {
        POSConnectivityAdaptor()
    }

    @MainActor var externalNavigation: POSExternalNavigationProviding {
        POSExternalNavigationAdaptor()
    }

    @MainActor var externalViews: POSExternalViewProviding {
        POSExternalViewAdaptor()
    }

    @MainActor var pinRecovery: POSPINRecoveryProviding {
        POSPINRecoveryService()
    }
}

// MARK: - Individual Service Adaptors

private struct POSAnalyticsAdaptor: POSAnalyticsProviding {
    let entryPoint: POSAnalyticsEntryPoint

    func track(event: WooAnalyticsEvent) {
        ServiceLocator.analytics.track(event: event)
    }

    func track(_ stat: WooAnalyticsStat) {
        track(stat, parameters: [:])
    }

    func track(_ stat: WooAnalyticsStat, parameters: [String: WooAnalyticsEventPropertyType] = [:]) {
        var properties = parameters
        if stat == .pointOfSaleLocked {
            // The launch lock can appear before Tracks has entered POS mode.
            properties[POSAnalyticsEntryPoint.propertyKey] = entryPoint.rawValue
        }
        ServiceLocator.analytics.track(stat, withProperties: properties)
    }

    func track(_ stat: WooAnalyticsStat, parameters: [String: WooAnalyticsEventPropertyType] = [:], error: Error) {
        ServiceLocator.analytics.track(stat, properties: parameters, error: error)
    }
}

private struct POSCurrencySettingsAdaptor: POSCurrencySettingsProviding {
    var currencySettings: CurrencySettings {
        ServiceLocator.currencySettings
    }
}

private struct POSFeatureFlagAdaptor: POSFeatureFlagProviding {
    func isFeatureFlagEnabled(_ flag: FeatureFlag) -> Bool {
        ServiceLocator.featureFlagService.isFeatureFlagEnabled(flag)
    }
}

private struct POSConnectivityAdaptor: POSConnectivityProviding {
    var connectivityObserver: ConnectivityObserver {
        ServiceLocator.connectivityObserver
    }
}

private struct POSExternalNavigationAdaptor: POSExternalNavigationProviding {
    @MainActor
    func navigateToCreateOrder() {
        guard let tabBar = AppDelegate.shared.tabBarController else { return }
        tabBar.posContainment.dismissFromPOS { [weak tabBar] in
            tabBar?.navigate(to: OrdersDestination.createOrder)
        }
    }
}

private struct POSExternalViewAdaptor: POSExternalViewProviding {
    func createSupportFormView(isPresented: Binding<Bool>, sourceTag: String) -> AnyView {
        AnyView(
            SupportForm(isPresented: isPresented,
                        viewModel: SupportFormViewModel(sourceTag: sourceTag,
                                                        mobileStatusReportProvider: MobileStatusReportProvider(),
                                                        defaultSite: ServiceLocator.stores.sessionManager.defaultSite))
        )
    }

    func createCouponCreationView(discountType: Coupon.DiscountType,
                                  showTypeSelection: Binding<Bool>,
                                  onSuccess: @escaping (Coupon) -> Void,
                                  dismissHandler: @escaping () -> Void,
                                  onDisappear: @escaping () -> Void) -> AnyView {
        AnyView(POSCouponCreationViewAdaptor(
            discountType: discountType,
            showTypeSelection: showTypeSelection,
            onSuccess: onSuccess,
            dismissHandler: dismissHandler,
            onDisappear: onDisappear
        ))
    }

    func createDiscountTypeSelectionSheet(isPresented: Binding<Bool>,
                                          title: String,
                                          cancelButtonTitle: String,
                                          onSelection: @escaping (Coupon.DiscountType) -> Void) -> AnyView {
        AnyView(POSDiscountTypeSelectionSheetAdaptor(
            isPresented: isPresented,
            title: title,
            cancelButtonTitle: cancelButtonTitle,
            onSelection: onSelection
        ))
    }

    func createAuthenticatedWebView(url: URL, title: String, completion: @escaping () -> Void) -> AnyView {
        AnyView(POSAuthenticatedStorePage(close: completion) {
            WCAuthenticatedWebView(url: url, title: title, completion: completion)
        })
    }
}
