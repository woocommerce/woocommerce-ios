import SwiftUI

public struct POSAuthenticatedStorePage<Content: View>: View {
    @Environment(\.posAccessSession) private var session
    @Environment(\.posMetrics) private var metrics

    private let close: () -> Void
    private let content: () -> Content

    public init(close: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.close = close
        self.content = content
    }

    public var body: some View {
        if POSExternalViewContext(session: session).canOpenAuthenticatedStorePage {
            content()
                .id(session.accessScope)
        } else {
            VStack(spacing: metrics.spacing.none) {
                POSModalCloseButton(accessibilityIdentifier: "pos-restricted-store-page-close", closeAction: close)
                    .posPadding(\.medium)
                POSListEmptyView(viewModel: RestrictedPage())
            }
            .background(Color.posSurface.ignoresSafeArea())
        }
    }

    private struct RestrictedPage: POSListEmptyViewModelProtocol {
        let title = NSLocalizedString(
            "pos.authenticatedStorePage.restricted.title",
            value: "Admin access required",
            comment: "Title shown when the current Point of Sale operator cannot open an authenticated store page."
        )
        let subtitle = NSLocalizedString(
            "pos.authenticatedStorePage.restricted.message",
            value: "Store pages open only when POS is unlocked with the Admin PIN.",
            comment: "Explains that authenticated store pages require the Admin PIN to unlock Point of Sale."
        )
        let icon = PointOfSaleAssets.lock.decorativeImage
        let buttonTitle: String? = nil
    }
}

#if DEBUG
#Preview {
    POSAuthenticatedStorePage(close: {}) {
        Color.clear
    }
    .environment(\.posAccessSession, MockPOSAccessSession(currentStaff: POSLocalRole.cashier.staff))
}
#endif
