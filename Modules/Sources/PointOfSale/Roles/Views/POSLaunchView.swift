import SwiftUI

public struct POSLaunchView<Content: View>: View {
    @State private var context: POSExternalViewContext?
    private var session: POSAccessSession? { context?.session }
    @State private var lockSettings: POSLockSettings
    @State private var guidedAccessActive: Bool?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private let siteID: Int64
    private let featureFlags: POSFeatureFlagProviding
    private let pinRecovery: POSPINRecoveryProviding
    private let analytics: POSAnalyticsProviding
    private let isReopening: Bool
    private let registerSession: (POSExternalViewContext, @escaping () -> Void) -> Bool
    private let onExit: () -> Void
    private let content: () -> Content

    public init(siteID: Int64,
                featureFlags: POSFeatureFlagProviding,
                pinRecovery: POSPINRecoveryProviding,
                analytics: POSAnalyticsProviding,
                isReopening: Bool,
                registerSession: @escaping (POSExternalViewContext, @escaping () -> Void) -> Bool,
                onExit: @escaping () -> Void,
                @ViewBuilder content: @escaping () -> Content) {
        self.siteID = siteID
        self.featureFlags = featureFlags
        self.pinRecovery = pinRecovery
        self.analytics = analytics
        self.isReopening = isReopening
        self.registerSession = registerSession
        self.onExit = onExit
        self.content = content
        _lockSettings = State(initialValue: POSLockSettings(siteID: siteID, analytics: analytics))
    }

    public var body: some View {
        GeometryReader { geometry in
            // Keep native compact windows compact; collapse regular windows that cannot fit two panes.
            let isCompactLayout = horizontalSizeClass == .compact || geometry.size.width < POSLaunchLayout.minimumSplitWidth
            launchContent
                .environment(\.posHeaderTopPadding, geometry.safeAreaInsets.top > POSLaunchLayout.maximumTopClearance ? 0 : nil)
                .environment(\.horizontalSizeClass, isCompactLayout ? .compact : .regular)
                .environment(\.posLayoutScale, isCompactLayout ? .compact : .regular)
                .environment(\.posPINRecovery, pinRecovery)
        }
    }

    private var launchContent: some View {
        Group {
            if let session {
                POSLockScreenOverlay(session: session, locksInBackground: { lockSettings.preferences.locksInBackground }) {
                    content().posApprovedExit(onExit: onExit)
                }
                    .environment(\.posAccessSession, session)
                    .environment(\.posExternalViewContext, context)
                    .environment(\.posLaunchLockSettings, lockSettings)
            } else if isReopening {
                Color.posSurfaceContainerLow.ignoresSafeArea()
            } else {
                PointOfSaleLoadingEntryPointView()
            }
        }
        .task {
            guard session == nil,
                  let created = try? await POSAccessSessionFactory.make(siteID: siteID,
                                                                       featureFlags: featureFlags,
                                                                       analytics: analytics,
                                                                       lockSettings: lockSettings,
                                                                       shouldCreate: { session == nil })
            else { return }

            let context = POSExternalViewContext(session: created)
            guard !Task.isCancelled, registerSession(context, { created.endSession() }) else {
                created.endSession()
                return
            }
            self.context = context
            observeGuidedAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.guidedAccessStatusDidChangeNotification)) { _ in
            observeGuidedAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            observeGuidedAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            let activeSession = session
            Task { await activeSession?.saveElapsedTime() }
        }
    }

    private func observeGuidedAccess() {
        guard session != nil, featureFlags.isFeatureFlagEnabled(.pointOfSaleRoles) else { return }
        let previous = guidedAccessActive
        let active = UIAccessibility.isGuidedAccessEnabled
        guidedAccessActive = active
        guard let previous, active != previous else { return }
        analytics.track(.pointOfSaleDeviceSecurityStateChanged,
                        parameters: ["method": "guided_access", "state": active ? "active" : "inactive"])
    }
}

private enum POSLaunchLayout {
    static let minimumSplitWidth: CGFloat = 700
    // Preserve usual phone and tablet padding; a taller system bar supplies the top clearance.
    static let maximumTopClearance: CGFloat = 64
}

extension EnvironmentValues {
    @Entry var posExternalViewContext: POSExternalViewContext?
    @Entry var posLaunchLockSettings: POSLockSettings?
}
