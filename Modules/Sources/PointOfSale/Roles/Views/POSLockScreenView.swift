import SwiftUI

struct POSLockScreenView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posLayoutScale) private var layoutScale
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.posPINRecovery) private var pinRecovery
    @State private var showSignOutAlert = false
    @StateObject private var dialogManager = POSModalManager()
    @StateObject private var coverManager = POSFullScreenCoverManager()
    @ScaledMetric(relativeTo: .body) private var statusLineHeight = POSPINEntryView.lockScreenStatusRowHeight
    @State private var model: POSLockScreenModel
    @State private var illustrationFrame: CGRect = .zero
    @State private var titleHeight: CGFloat = 0
    @State private var keypadHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    @State private var intro = POSLockScreenIntro()
    @AccessibilityFocusState private var isTitleFocused: Bool
    private let animatesLock: Bool
    #if DEBUG
    private var previewEnteredPIN: String?
    #endif

    init(session: POSAccessSession) {
        self._model = State(initialValue: POSLockScreenModel(session: session))
        self.animatesLock = true
    }

    var body: some View {
        GeometryReader { geometry in
            let configuration = layoutConfiguration(viewportSize: geometry.size)
            ScrollView {
                content(viewportSize: geometry.size, configuration: configuration)
                    .padding(.horizontal, metrics.padding.xxLarge)
                    .padding(.vertical, configuration.verticalPadding)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .coordinateSpace(name: Constants.coordinateSpace)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(isIntroActive)
            .onChange(of: reduceMotion) { _, reduced in
                if reduced { intro.cancel() }
            }
            // The intro hides the lock's content from VoiceOver, so focus moves to the title once it is readable.
            .onChange(of: isIntroActive, initial: true) { _, isActive in
                guard !isActive else { return }
                // The title rejoins the accessibility tree in this update; focus it on the next turn.
                Task { @MainActor in isTitleFocused = true }
            }
            .task(id: isLayoutMeasured) {
                guard isLayoutMeasured else { return }
                await intro.run(shouldAnimate: animatesLock && !reduceMotion
                                && configuration.showsIllustration)
            }
        }
        .background(Color.posSurfaceBright.ignoresSafeArea())
        .posDialog(isPresented: $showSignOutAlert) {
            POSDialog(title: Localization.logOutTitle,
                      message: Localization.logOutMessage,
                      primaryAction: .init(title: Localization.logOut, accessibilityIdentifier: "pos-pin-recovery-log-out", action: {
                          dismissSignOutAlert()
                          pinRecovery.signOut()
                      }),
                      secondaryAction: .init(title: Localization.cancel, action: dismissSignOutAlert),
                      closeAction: .init(accessibilityLabel: Localization.close,
                                         accessibilityIdentifier: "pos-pin-recovery-close",
                                         action: dismissSignOutAlert))
        }
        .posRootModal()
        .environmentObject(dialogManager)
        .environmentObject(coverManager)
        .task { await model.observeWait() }
        .onDisappear {
            intro.cancel()
            // Lets VoiceOver move focus to the unlocked POS instead of a removed key.
            if !model.isLocked {
                AccessibilityNotification.ScreenChanged().post()
            }
        }
    }
}

private extension POSLockScreenView {
    func dismissSignOutAlert() {
        showSignOutAlert = false
    }

    var isCompactHeight: Bool {
        verticalSizeClass == .compact
    }

    func layoutConfiguration(viewportSize: CGSize) -> POSLockScreenLayout {
        POSLockScreenLayout(viewportSize: viewportSize,
                            preferredKeySize: layoutScale == .compact ? Constants.compactKeySize : Constants.regularKeySize,
                            titleHeight: titleHeight,
                            illustrationHeight: POSLockIllustration.size,
                            // Reserve the two-line wait message so keys do not resize when feedback replaces the dots.
                            statusHeight: statusLineHeight * Constants.statusLineCount,
                            footerHeight: footerHeight,
                            isCompactHeight: isCompactHeight, metrics: metrics)
    }

    /// One column in every orientation keeps the PIN entry's identity, so rotating does not clear entered digits.
    func content(viewportSize: CGSize, configuration: POSLockScreenLayout) -> some View {
        VStack(spacing: configuration.sectionSpacing) {
            header(showsIllustration: configuration.showsIllustration,
                   viewportSize: viewportSize)
                .zIndex(1)
            VStack(spacing: configuration.sectionSpacing) {
                pinEntry(keySize: configuration.keySize)
                    .frame(maxWidth: POSPINEntryView.contentWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { keypadHeight = $0 }
                Button { showSignOutAlert = true } label: {
                    Text(Localization.forgotPIN)
                        .font(.posBodyMediumRegular(underline: true))
                        .foregroundStyle(Color.posOnSurfaceVariantHighest)
                        .posPadding(.horizontal, \.medium)
                        .frame(minWidth: Constants.minimumTapTargetSize, minHeight: Constants.minimumTapTargetSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.posPlain)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { footerHeight = $0 }
                .disabled(model.pinEntryState == .loading)
                .accessibilityIdentifier("pos-lock-forgot-pin")
            }
            .opacity(showsContent ? 1 : 0)
            .offset(y: introOffset(viewportSize: viewportSize).height)
            .allowsHitTesting(!isIntroActive)
            .accessibilityHidden(isIntroActive)
        }
    }

    func header(showsIllustration: Bool, viewportSize: CGSize) -> some View {
        VStack(spacing: metrics.spacing.none) {
            ZStack {
                // The stationary slot supplies geometry; measuring the moving icon would feed its offset back into itself.
                Color.clear
                    .frame(width: POSLockIllustration.size, height: POSLockIllustration.size)
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named(Constants.coordinateSpace)) }) {
                        illustrationFrame = $0
                    }
                POSLockIllustration(isOpen: isIntroActive && intro.phase == .appearing)
                    .offset(introOffset(viewportSize: viewportSize))
                    .opacity(!isIntroActive || isLayoutMeasured ? 1 : 0)
            }
                .padding(.bottom, metrics.spacing.xLarge)
                .opacity(showsIllustration ? 1 : 0)
                .frame(height: showsIllustration ? nil : 0)
            Text(Localization.title)
                .font(.posBodyXLargeBold)
                .foregroundStyle(Color.posOnSurface)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { titleHeight = $0 }
                .opacity(showsContent ? 1 : 0)
                .offset(y: introOffset(viewportSize: viewportSize).height)
                .accessibilityHidden(isIntroActive)
        }
    }

    var isLayoutMeasured: Bool {
        illustrationFrame.height > 0 && titleHeight > 0 && keypadHeight > 0 && footerHeight > 0
    }

    var isIntroActive: Bool {
        animatesLock && !reduceMotion && intro.phase != .finished
    }

    var showsContent: Bool {
        !isIntroActive || intro.phase == .revealing
    }

    func introOffset(viewportSize: CGSize) -> CGSize {
        guard isIntroActive, intro.phase != .revealing else { return .zero }
        return CGSize(width: viewportSize.width / 2 - illustrationFrame.midX,
                      height: viewportSize.height / 2 - illustrationFrame.midY)
    }

    func pinEntry(keySize: CGFloat) -> some View {
        let view = POSPINEntryView(state: model.pinEntryState, style: .lockScreen(keySize: keySize), onComplete: { pin in
            await model.signIn(withPIN: pin)
        })
        #if DEBUG
        if let previewEnteredPIN {
            return view.previewing(enteredPIN: previewEnteredPIN)
        }
        #endif
        return view
    }

    enum Constants {
        static let minimumTapTargetSize: CGFloat = 44
        static let regularKeySize: CGFloat = 90
        static let compactKeySize: CGFloat = 72
        static let statusLineCount: CGFloat = 2
        static let coordinateSpace = "posLockScreen"
    }
}

// MARK: - Localization

private extension POSLockScreenView {
    enum Localization {
        static let forgotPIN = NSLocalizedString(
            "pos.lockScreen.forgotPIN.button", value: "Forgot PIN?",
            comment: "Button on the POS lock screen that offers logging out to remove POS PINs."
        )
        static let logOutTitle = NSLocalizedString(
            "pos.lockScreen.forgotPIN.logOutConfirmation.title", value: "Log out and remove PINs?",
            comment: "Title of the confirmation before logging out from the POS PIN lock to remove forgotten PINs."
        )
        static let logOutMessage = NSLocalizedString(
            "pos.lockScreen.forgotPIN.logOutConfirmation.message",
            value: "This removes all POS PINs and lock settings on this device. Any orders in progress will be lost. " +
                "You'll need to log in again to use POS.",
            comment: "Explains the consequences of logging out from the POS PIN lock to remove forgotten PINs."
        )
        static let logOut = NSLocalizedString(
            "pos.lockScreen.forgotPIN.logOut", value: "Log out",
            comment: "Confirms logging out to remove POS PINs and lock settings on this device."
        )
        static let cancel = NSLocalizedString(
            "pos.lockScreen.forgotPIN.cancel", value: "Cancel",
            comment: "Closes the log out confirmation and keeps POS locked."
        )
        static let close = NSLocalizedString(
            "pos.lockScreen.forgotPIN.close", value: "Close",
            comment: "Accessibility label of the button that dismisses the Forgot PIN dialog and keeps POS locked."
        )
        static let title = NSLocalizedString(
            "pos.lockScreen.unlockPOS.title",
            value: "Enter your PIN to unlock POS",
            comment: "Title shown on the POS lock screen."
        )
    }
}

// MARK: - Preview

#if DEBUG
extension POSLockScreenView {
    init(model: POSLockScreenModel, animatesLock: Bool = false) {
        self._model = State(initialValue: model)
        self.animatesLock = animatesLock
    }

    static func preview(_ state: POSPINEntryState, enteredPIN: String? = nil) -> POSLockScreenView {
        let session = MockPOSAccessSession(isLocked: true, checkLockoutResult: Self.previewLockoutResult(for: state))
        var view = POSLockScreenView(model: POSLockScreenModel(session: session, initialPinEntryState: state))
        view.previewEnteredPIN = enteredPIN
        return view
    }

    private static func previewLockoutResult(for state: POSPINEntryState) -> Result<Void, POSAuthError> {
        switch state {
        case .waiting(let remainingSeconds): .failure(.rateLimited(remainingSeconds: remainingSeconds))
        case .unavailable: .failure(.unknown)
        default: .success(())
        }
    }
}

#Preview("Locking") {
    POSLockScreenView(session: MockPOSAccessSession(isLocked: true))
}

#Preview("Idle") {
    POSLockScreenView.preview(.idle)
}

#Preview("Two digits") {
    POSLockScreenView.preview(.idle, enteredPIN: "12")
}

#Preview("Incorrect PIN") {
    POSLockScreenView.preview(.error(kind: .invalidPIN))
}

#Preview("Wait") {
    POSLockScreenView.preview(.waiting(remainingSeconds: 30))
}
#endif
