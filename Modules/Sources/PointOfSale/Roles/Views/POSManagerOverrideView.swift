import SwiftUI

struct POSManagerOverrideView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.posLayoutScale) private var layoutScale
    @Environment(\.isPOSModalFullScreenFlow) private var isFullScreenFlow

    @State private var contentHeightAboveKeypad: CGFloat = 0

    let handler: POSManagerOverrideHandler
    let request: POSManagerOverrideRequest

    var body: some View {
        VStack(spacing: metrics.spacing.small) {
            if !isFullScreenFlow {
                POSModalCloseButton(accessibilityLabel: Localization.close, closeAction: { handler.cancel() })
            }
            fittedContent
        }
        .frame(maxWidth: POSPINEntryView.contentWidth)
        .padding(.horizontal, isFullScreenFlow ? metrics.padding.large : metrics.padding.none)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .task(id: request.id) {
            handler.requestPresented(request.id)
            await handler.observeWait()
        }
    }
}

private extension POSManagerOverrideView {
    var preferredKeySize: CGFloat {
        layoutScale == .compact ? Constants.compactKeySize : Constants.regularKeySize
    }

    var fittedContent: some View {
        let preferredKeypadHeight = POSPINEntryViewHelper.lockScreenKeypadSize(keySize: preferredKeySize, metrics: metrics).height
        return GeometryReader { geometry in
            let compactSpacing = verticalSizeClass == .compact || geometry.size.height < preferredKeypadHeight
            let spacing = compactSpacing ? metrics.spacing.small : metrics.spacing.medium
            let keypadSpace = CGSize(width: geometry.size.width, height: max(0, geometry.size.height - contentHeightAboveKeypad))
            let keySize = POSPINEntryViewHelper.fittedKeySize(in: keypadSpace, preferred: preferredKeySize,
                                                             minimum: Constants.minimumKeySize, metrics: metrics)
            let keypadHeight = POSPINEntryViewHelper.lockScreenKeypadSize(keySize: keySize, metrics: metrics).height

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: spacing) {
                        POSManagerOverrideHeader(reason: request.reason, spacing: compactSpacing ? metrics.spacing.xSmall : metrics.spacing.small)
                        POSPINEntryView(state: pinEntryState,
                                        style: .approval(keySize: keySize, spacing: spacing),
                                        onComplete: { pin in await handler.submit(pin: pin) })
                    }
                    .onGeometryChange(for: CGFloat.self) { max(0, $0.size.height - keypadHeight) } action: {
                        contentHeightAboveKeypad = $0
                    }
                    .frame(minHeight: geometry.size.height)
                    .id(Constants.contentScrollID)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: showsPINFeedback) { _, showsFeedback in
                    // A PIN submitted from the bottom row can leave the feedback above the visible area.
                    if showsFeedback { scroll.scrollTo(Constants.contentScrollID, anchor: .top) }
                }
            }
        }
        .frame(idealHeight: preferredKeypadHeight + contentHeightAboveKeypad,
               maxHeight: isFullScreenFlow ? .infinity : preferredKeypadHeight + contentHeightAboveKeypad)
    }

    var pinEntryState: POSPINEntryState {
        handler.pinEntryState(for: request.id)
    }

    var showsPINFeedback: Bool {
        switch pinEntryState {
        case .error, .waiting, .unavailable: true
        case .idle, .checkingLockout, .loading: false
        }
    }

    enum Constants {
        static let contentScrollID = "approval-content"
        static let compactKeySize: CGFloat = 72
        static let regularKeySize: CGFloat = 90
        static let minimumKeySize: CGFloat = 44
    }

    enum Localization {
        static let close = NSLocalizedString(
            "pos.managerOverride.close",
            value: "Close",
            comment: "Accessibility label for dismissing the POS manager approval screen."
        )
    }
}

private struct POSManagerOverrideHeader: View {
    let reason: String
    let spacing: CGFloat

    var body: some View {
        VStack(spacing: spacing) {
            title
            Text(reason)
                .font(.posBodyMediumRegular())
                .foregroundStyle(Color.posOnSurfaceVariantHighest)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    var title: some View {
        Text(Localization.title)
            .font(.posHeadingBold)
            .foregroundStyle(Color.posOnSurface)
            .accessibilityAddTraits(.isHeader)
    }

    enum Localization {
        static let title = NSLocalizedString(
            "pos.managerOverride.approvalRequired.title",
            value: "Approval required",
            comment: "Title shown on the POS manager approval modal."
        )
    }
}

extension POSModalStyle {
    static let pinApproval = POSModalStyle(size: .small, height: .hug, header: .shown(title: POSManagerOverrideHeader.Localization.title),
                                           compactStyle: .fullScreen())
}
