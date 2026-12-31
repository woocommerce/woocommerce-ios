import SwiftUI

struct POSAccessControlSetupView: View {
    let onLearnMore: () -> Void
    let onGetStarted: () -> Void

    var body: some View {
        POSListEmptyView(viewModel: EmptyViewModel(),
                         actionAccessibilityIdentifier: "pos-security-get-started",
                         onAction: onGetStarted)
            .environment(\.openURL, OpenURLAction { url in
                guard url == POSConstants.URLs.pointOfSaleSecurityDocumentation.asURL() else {
                    return .discarded
                }
                onLearnMore()
                return .handled
            })
    }

    struct EmptyViewModel: POSListEmptyViewModelProtocol {
        let title = Localization.title
        let subtitle = String.localizedStringWithFormat(Localization.message, Localization.documentationLink)
        let buttonTitle: String? = Localization.getStarted
        let icon = PointOfSaleAssets.accessControl.decorativeImage

        var attributedSubtitle: AttributedString {
            var message = AttributedString(subtitle)
            if let range = message.range(of: Localization.documentationLink) {
                message[range].link = POSConstants.URLs.pointOfSaleSecurityDocumentation.asURL()
                message[range].foregroundColor = Color.posPrimary
                message[range].underlineStyle = .single
            }
            return message
        }
    }

    private enum Localization {
        static let title = NSLocalizedString("pos.security.accessControl.title", value: "Set up access control",
                                             comment: "Title on POS Security before any PIN is set.")
        static let message = NSLocalizedString(
            "pos.security.accessControl.messageWithDocumentation",
            value: "Use PINs to manage what your team can do in the app.\nFor more details %1$@.",
            comment: "Explanation before PIN setup. %1$@ is the link “visit the documentation”."
        )
        static let documentationLink = NSLocalizedString(
            "pos.security.accessControl.documentationLink",
            value: "visit the documentation",
            comment: "Link to the Security and PINs guide in the sentence “For more details %1$@.”"
        )
        static let getStarted = NSLocalizedString("pos.security.accessControl.getStarted", value: "Get started",
                                                  comment: "Button on POS Security that starts setting the admin PIN.")
    }
}

struct POSPINSetupFlowView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.posModalDismissAction) private var dismissModal
    @Environment(\.posModalHasHeader) private var hasHeader
    private let flow: POSPINSetupFlow
    @State private var pinContentHeightAboveKeypad: CGFloat = 0
    private let controller: POSSecuritySettingsController
    private let close: () -> Void
    private let setUpGuidedAccess: () -> Void

    init(flow: POSPINSetupFlow,
         controller: POSSecuritySettingsController,
         close: @escaping () -> Void,
         setUpGuidedAccess: @escaping () -> Void) {
        self.controller = controller
        self.close = close
        self.setUpGuidedAccess = setUpGuidedAccess
        self.flow = flow
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .posModalStepTitle(title.isEmpty ? nil : title,
                               reservingHeightFor: [flow.configuration.copy.chooseTitle, flow.configuration.copy.confirmTitle],
                               accessibilityIdentifier: "pos-pin-setup-title")
            .posModalFlowBackAction(enabled: hasHeader && flow.canGoBack) { flow.goBack() }
            .posModalFlowCloseAction(accessibilityIdentifier: "pos-pin-setup-close", action: closeFlow)
            .posModalPadding(fillsAvailableSpace: usesAccessibilityFullScreen)
            .posModalFullScreen(usesAccessibilityFullScreen)
            .posInteractiveDismissDisabled(flow.step == .saving || !flow.canClose)
            .onChange(of: controller.isVisible) { _, isVisible in
                if !isVisible {
                    dismissModal?()
                }
            }
            .onChange(of: flow.feedback) { _, feedback in
                if let feedback {
                    AccessibilityNotification.Announcement(message(for: feedback)).post()
                }
            }
            .onDisappear { flow.discard() }
            .accessibilityIdentifier("pos-pin-setup")
    }
}

private extension POSPINSetupFlowView {
    var usesAccessibilityFullScreen: Bool {
        horizontalSizeClass == .regular && dynamicTypeSize.isAccessibilitySize
    }

    var title: String {
        switch flow.step {
        case .choose: flow.configuration.copy.chooseTitle
        case .confirm: flow.configuration.copy.confirmTitle
        case .saving, .saved, .guidedAccessOffer: ""
        }
    }

    @ViewBuilder
    var content: some View {
        switch flow.step {
        case .choose, .confirm:
            pinEntry
        case .saving:
            ProgressView()
                .progressViewStyle(POSProgressViewStyle())
        case .saved:
            messagePage(art: savedCheck, title: flow.configuration.copy.savedTitle, message: flow.configuration.copy.savedMessage) {
                Button(flow.configuration.successAction.title) {
                    if flow.continueFromSuccess() { closeFlow() }
                }
                    .buttonStyle(POSFilledButtonStyle(size: .normal))
                    .if(flow.configuration.successAction == .done) { $0.posModalDismissButton() }
            }
            .transition(.opacity.animation(Constants.offerFade))
        case .guidedAccessOffer:
            messagePage(art: POSLockIllustration(), title: Localization.offerTitle, message: Localization.offerMessage) {
                Button(Localization.setUpGuidedAccess) {
                    if flow.close() {
                        setUpGuidedAccess()
                    }
                }
                    .buttonStyle(POSFilledButtonStyle(size: .normal))
                Button(Localization.maybeLater, action: closeFlow)
                    .buttonStyle(POSOutlinedButtonStyle(size: .normal))
                    .posModalDismissButton()
            }
            .transition(.opacity.animation(Constants.offerFade.delay(Constants.offerFadeDuration)))
        }
    }

    var pinEntry: some View {
        GeometryReader { geometry in
            let keySize = keySize(fitting: geometry.size)
            let keypadHeight = POSPINEntryViewHelper.lockScreenKeypadSize(keySize: keySize, metrics: metrics).height
            let verticalInset = min(metrics.padding.xLarge, max(0, (geometry.size.height - keypadHeight - pinContentHeightAboveKeypad) / 2))
            let feedbackHeadroom = dynamicTypeSize.isAccessibilitySize ? 0 : POSPINEntryView.setupFeedbackRise
            ScrollViewReader { proxy in
                ScrollView {
                    POSPINEntryView(state: flow.pinEntryState,
                                    style: .setup(keySize: keySize, page: page,
                                                  feedback: flow.feedback.map(message(for:)),
                                                  feedbackMessages: feedbackMessages,
                                                  feedbackHeadroom: feedbackHeadroom),
                                    onComplete: { pin in await flow.submit(pin) })
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, feedbackHeadroom)
                        .onGeometryChange(for: CGFloat.self, of: { max(0, $0.size.height - keypadHeight) }) {
                            pinContentHeightAboveKeypad = $0
                        }
                        .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - 2 * verticalInset))
                        .id(Constants.pinEntryTopID)
                }
                .contentMargins(.vertical, verticalInset, for: .scrollContent)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: flow.pageID) { proxy.scrollTo(Constants.pinEntryTopID, anchor: .top) }
                .onChange(of: flow.feedback) { _, feedback in
                    if feedback != nil {
                        proxy.scrollTo(Constants.pinEntryTopID, anchor: .top)
                    }
                }
            }
        }
        .clipped()
    }

    var feedbackMessages: [String] {
        [POSPINSetupFlow.Feedback.mismatch, .failure(.pinMatchesOtherRole), .failure(.storageFailure)].map(message(for:))
    }

    var savedCheck: some View {
        PointOfSaleAssets.checkCircle.decorativeImage
            .resizable()
            .scaledToFit()
            .frame(width: metrics.statusIconSize.fullScreen, height: metrics.statusIconSize.fullScreen)
    }

    var page: POSPINEntryPage {
        POSPINEntryPage(id: flow.pageID, edge: flow.step == .confirm ? .trailing : .leading)
    }

    func keySize(fitting size: CGSize) -> CGFloat {
        POSPINEntryViewHelper.lockScreenKeySize(fitting: CGSize(width: size.width, height: size.height - pinContentHeightAboveKeypad),
                                               preferred: metrics.pinKeySize,
                                               metrics: metrics)
    }

    @ViewBuilder
    func messagePage<Art: View, Actions: View>(art: Art,
                                               title: String,
                                               message: String,
                                               @ViewBuilder actions: () -> Actions) -> some View {
        let explanation = VStack(spacing: metrics.spacing.medium) {
            art
                .padding(.bottom, metrics.padding.medium)
            Text(title)
                .font(.posHeadingBold)
                .foregroundStyle(Color.posOnSurface)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.posBodyLargeRegular())
                .foregroundStyle(Color.posOnSurfaceVariantHighest)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : Constants.messageMaxWidth)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .posPadding(\.large)
        .frame(maxWidth: .infinity)
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView {
                VStack(spacing: metrics.spacing.medium) {
                    explanation
                    actions()
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .clipped()
        } else {
            VStack(spacing: metrics.spacing.medium) {
                ScrollView { explanation }
                    .scrollBounceBehavior(.basedOnSize)
                    .defaultScrollAnchor(.center)
                    .clipped()
                actions()
            }
        }
    }

    func message(for feedback: POSPINSetupFlow.Feedback) -> String {
        switch feedback {
        case .mismatch: POSSecuritySettingsView.Localization.mismatch
        case .failure(.pinMatchesOtherRole): POSSecuritySettingsView.Localization.distinctPINs
        case .failure: POSSecuritySettingsView.Localization.storageError
        }
    }

    func closeFlow() {
        if flow.close() {
            close()
        }
    }

    enum Constants {
        static let pinEntryTopID = "pin-entry-top"
        static let messageMaxWidth: CGFloat = 470
        static let offerFadeDuration: TimeInterval = 0.3
        static let offerFade: Animation = .easeInOut(duration: offerFadeDuration)
    }

    enum Localization {
        static let offerTitle = NSLocalizedString("pos.adminPINOnboarding.guidedAccess.title", value: "Keep your device on POS",
                                                  comment: "Title of the optional Guided Access offer after admin PIN setup.")
        static let offerMessage = NSLocalizedString("pos.adminPINOnboarding.guidedAccess.message",
                                                    value: "Enable Guided Access to prevent users from switching to other apps.",
                                                    comment: "Explains the optional iOS Guided Access feature after admin PIN setup.")
        static let setUpGuidedAccess = NSLocalizedString("pos.adminPINOnboarding.guidedAccess.setUp", value: "Set up Guided Access",
                                                         comment: "Button that starts setting up iOS Guided Access.")
        static let maybeLater = NSLocalizedString("pos.adminPINOnboarding.guidedAccess.maybeLater", value: "Maybe later",
                                                  comment: "Button that skips the Guided Access offer and returns to Security.")
    }
}

#if DEBUG
#Preview("Set up access control") {
    POSAccessControlSetupView(onLearnMore: {}, onGetStarted: {})
        .background(Color.posSurface)
}
#endif
