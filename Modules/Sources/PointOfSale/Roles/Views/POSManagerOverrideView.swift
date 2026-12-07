import SwiftUI

struct POSManagerOverrideView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isPOSModalFullScreenFlow) private var isFullScreenFlow

    let handler: POSManagerOverrideHandler
    let request: POSManagerOverrideRequest

    var body: some View {
        Group {
            if isCompactWidth {
                compactContent
            } else {
                modalContent
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .task(id: request.id) {
            handler.requestPresented(request.id)
            await handler.observeWait()
        }
    }
}

private extension POSManagerOverrideView {
    var isCompactWidth: Bool {
        horizontalSizeClass == .compact
    }

    var modalContent: some View {
        VStack(spacing: metrics.spacing.large) {
            header

            pinEntry
                .frame(height: POSPINEntryView.preferredHeight)
        }
        .frame(maxWidth: POSPINEntryView.contentWidth)
        .padding(.top, metrics.padding.large)
        .posModalCloseButton(action: { handler.cancel() }, accessibilityLabel: Localization.close)
        .fixedSize(horizontal: false, vertical: true)
    }

    var compactContent: some View {
        // Equal space above and below the dots, as on the lock and PIN setup screens.
        VStack(spacing: POSPINEntryView.contentSpacing) {
            header

            pinEntry
                .frame(height: POSPINEntryView.preferredHeight)
        }
        .frame(maxWidth: POSPINEntryView.contentWidth)
        .padding(.horizontal, metrics.padding.large)
        .posModalCloseButton(action: { handler.cancel() }, accessibilityLabel: Localization.close)
        .padding(metrics.padding.large)
        // Outside the full-screen flow, size to content and let the modal center it.
        .frame(maxHeight: isFullScreenFlow ? .infinity : nil)
        .fixedSize(horizontal: false, vertical: !isFullScreenFlow)
    }

    var header: some View {
        VStack(spacing: metrics.spacing.medium) {
            title
            reason
        }
    }

    var title: some View {
        Text(Localization.title)
            .font(.posHeadingBold)
            .foregroundStyle(Color.posOnSurface)
            .multilineTextAlignment(.center)
            .lineLimit(1)
            .minimumScaleFactor(Constants.titleMinimumScaleFactor)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    var reason: some View {
        Text(request.reason)
            .font(.posBodyMediumRegular())
            .foregroundStyle(Color.posOnSurfaceVariantHighest)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(Constants.compactReasonMinimumScaleFactor)
            .fixedSize(horizontal: false, vertical: true)
    }

    var pinEntry: some View {
        POSPINEntryView(state: handler.pinEntryState(for: request.id),
                        style: .approval,
                        onComplete: { pin in await handler.submit(pin: pin) })
    }

    enum Localization {
        static let title = NSLocalizedString(
            "pos.managerOverride.approvalRequired.title",
            value: "Approval required",
            comment: "Title shown on the POS manager approval modal."
        )
        static let close = NSLocalizedString(
            "pos.managerOverride.close",
            value: "Close",
            comment: "Accessibility label for dismissing the POS manager approval screen."
        )
    }

    enum Constants {
        static let titleMinimumScaleFactor: CGFloat = 0.75
        static let compactReasonMinimumScaleFactor: CGFloat = 0.9
    }
}
