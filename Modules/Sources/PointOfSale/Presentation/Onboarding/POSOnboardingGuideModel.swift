import Foundation
import struct WooFoundation.WooAnalyticsEvent

/// Decides once per POS session whether the onboarding guide covers POS, and records the merchant's choice.
@MainActor
@Observable
final class POSOnboardingGuideModel {
    enum Visibility: Equatable {
        case undetermined
        case visible
        case hidden
    }

    private(set) var visibility: Visibility = .undetermined
    private(set) var wasShown = false

    private let siteID: Int64
    private let featureFlags: POSFeatureFlagProviding
    private let hasOpenedPOSBefore: Bool
    private let preferences: POSOnboardingGuidePreferenceStoring
    private let analytics: POSAnalyticsProviding

    init(siteID: Int64,
         featureFlags: POSFeatureFlagProviding,
         preferences: POSOnboardingGuidePreferenceStoring = POSOnboardingGuidePreferences(),
         analytics: POSAnalyticsProviding) {
        self.siteID = siteID
        self.featureFlags = featureFlags
        // Read before POS loads and marks itself opened, so this session still sees the value from before.
        self.hasOpenedPOSBefore = preferences.hasOpenedPOS
        self.preferences = preferences
        self.analytics = analytics
    }

    /// Settles once per POS session. The checks that don't need eligibility run first, so POS doesn't wait for it
    /// when the guide can't show. A store that becomes eligible later in the session has already started POS.
    func resolveVisibility(eligibilityState: POSEligibilityState?) {
        guard visibility == .undetermined else {
            return
        }
        // Only merchants new to POS see the guide, so merchants who already sell with it aren't interrupted.
        guard featureFlags.isFeatureFlagEnabled(.pointOfSaleOnboardingGuide),
              !hasOpenedPOSBefore,
              !preferences.hasCompletedGuide(for: siteID) else {
            visibility = .hidden
            return
        }
        guard let eligibilityState else {
            return
        }
        guard eligibilityState == .eligible else {
            visibility = .hidden
            return
        }
        visibility = .visible
        wasShown = true
        analytics.track(event: WooAnalyticsEvent.POSOnboardingGuide.shown())
    }

    func stepViewed(_ step: POSOnboardingGuideStep) {
        analytics.track(event: WooAnalyticsEvent.POSOnboardingGuide.stepViewed(step: step))
    }

    func startSellingTapped(on step: POSOnboardingGuideStep) {
        analytics.track(event: WooAnalyticsEvent.POSOnboardingGuide.startSellingTapped(step: step))
        preferences.markGuideCompleted(for: siteID)
        visibility = .hidden
    }

    /// POS counts as opened once its items load, so leaving from the guide or the ineligible screen
    /// still shows the guide next time, like on Android. Start selling hides the guide for the store
    /// on its own, even if POS then fails to load.
    func posLoaded() {
        preferences.markPOSOpened()
    }

    func exitTapped(on step: POSOnboardingGuideStep) {
        analytics.track(event: WooAnalyticsEvent.POSOnboardingGuide.exitTapped(step: step))
    }

    func videoTapped(on step: POSOnboardingGuideStep) {
        analytics.track(event: WooAnalyticsEvent.POSOnboardingGuide.videoTapped(step: step))
    }
}
