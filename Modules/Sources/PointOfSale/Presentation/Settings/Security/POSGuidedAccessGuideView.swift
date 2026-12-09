import SwiftUI

struct POSGuidedAccessGuideView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.posModalParentSize) private var parentSize
    @Environment(\.isPOSModalFullScreenFlow) private var isFullScreenFlow
    private let guide: POSGuidedAccessGuide
    private let close: () -> Void
    private let openSettings: () -> Void

    init(guide: POSGuidedAccessGuide, close: @escaping () -> Void, openSettings: @escaping () -> Void) {
        self.guide = guide
        self.close = close
        self.openSettings = openSettings
    }

    var body: some View {
        VStack(spacing: metrics.spacing.medium) {
            if !isFullScreenFlow {
                POSModalCloseButton(accessibilityLabel: Localization.close,
                                    accessibilityIdentifier: "pos-guided-access-guide-close",
                                    closeAction: close)
            }
            if dynamicTypeSize.isAccessibilitySize {
                scrollablePage
            } else {
                ViewThatFits(in: .vertical) {
                    page(reservingHeight: true)
                    scrollablePage
                }
            }
        }
        .posModalSizing(fillsAvailableSpace: usesAccessibilityFullScreen)
        .posModalFullScreen(usesAccessibilityFullScreen)
        .accessibilityIdentifier("pos-guided-access-guide")
    }
}

private extension POSGuidedAccessGuideView {
    var slide: POSGuidedAccessGuideSlide {
        guide.slide
    }

    var isCompact: Bool {
        horizontalSizeClass == .compact
    }

    var usesAccessibilityFullScreen: Bool {
        !isCompact && dynamicTypeSize.isAccessibilitySize
    }

    var scrollablePage: some View {
        ScrollView {
            page(reservingHeight: false)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    func page(reservingHeight: Bool) -> some View {
        VStack(spacing: metrics.spacing.medium) {
            VStack(spacing: isCompact ? metrics.spacing.xxLarge : metrics.spacing.medium) {
                Text(Localization.title)
                    .font(.posHeadingBold)
                    .foregroundStyle(Color.posOnSurface)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                slideContent(reservingCaptionHeight: reservingHeight)
                    .frame(maxHeight: reservingHeight ? .infinity : nil)
            }
            actionButton(reservingHeight: reservingHeight)
        }
    }

    /// One illustration follows the slides, so swipes change the slide instead of paging separate views.
    func slideContent(reservingCaptionHeight: Bool) -> some View {
        VStack(spacing: metrics.spacing.xLarge) {
            // In compact width the arrow tap targets add space above the dots.
            VStack(spacing: isCompact ? metrics.spacing.small : metrics.spacing.xLarge) {
                HStack(spacing: metrics.spacing.none) {
                    if !isCompact {
                        arrow(to: slide.previous, icon: "arrow.backward", label: Localization.previous)
                        Spacer(minLength: metrics.spacing.none)
                    }
                    illustration
                    if !isCompact {
                        Spacer(minLength: metrics.spacing.none)
                        arrow(to: slide.next, icon: "arrow.forward", label: Localization.next)
                    }
                }
                HStack(spacing: metrics.spacing.medium) {
                    if isCompact {
                        arrow(to: slide.previous, icon: "arrow.backward", label: Localization.previous)
                    }
                    pageIndicator
                    if isCompact {
                        arrow(to: slide.next, icon: "arrow.forward", label: Localization.next)
                    }
                }
            }
            caption(reservingHeight: reservingCaptionHeight)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: Constants.swipeDistance).onEnded(swipe))
    }

    @ViewBuilder
    var illustration: some View {
        let device = Self.illustrationDevice(idiom: UIDevice.current.userInterfaceIdiom, isCompact: isCompact, parentSize: parentSize)
        let size = POSGuidedAccessIllustration.size(for: device)
        let drawing = POSGuidedAccessIllustration(slide: slide, device: device).id(device)
        if dynamicTypeSize.isAccessibilitySize {
            // The scroll view of large text sizes has no height to fit, so only the width limits the drawing.
            let arrowsWidth = isCompact ? 0 : 2 * Constants.arrowSize
            let availableWidth = max(0, parentSize.width - 2 * metrics.padding.xxLarge - arrowsWidth)
            let width = isCompact ? availableWidth : min(Constants.illustrationAreaSize.width, availableWidth)
            let scale = min(1, width / size.width)
            drawing.scaleEffect(scale).frame(width: size.width * scale, height: size.height * scale)
        } else {
            GeometryReader { proxy in
                let maximumScale = isCompact ? Constants.maximumCompactScale : 1
                let scale = min(maximumScale, proxy.size.width / size.width, proxy.size.height / size.height)
                drawing.scaleEffect(scale).frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(maxWidth: isCompact ? .infinity : Constants.illustrationAreaSize.width,
                   minHeight: Constants.minimumIllustrationHeight,
                   maxHeight: isCompact ? .infinity : Constants.illustrationAreaSize.height)
        }
    }

    var pageIndicator: some View {
        POSPageIndicator(pageCount: POSGuidedAccessGuideSlide.allCases.count,
                         currentPage: Binding(get: { slide.rawValue }, set: { show(POSGuidedAccessGuideSlide(rawValue: $0)) }))
    }

    func caption(reservingHeight: Bool) -> some View {
        Group {
            if reservingHeight {
                // Fixed layouts keep their height between slides; scrolling layouts need only the active text.
                ZStack {
                    ForEach(POSGuidedAccessGuideSlide.allCases, id: \.self) { page in
                        Text(Self.caption(for: page))
                            .opacity(page == slide ? 1 : 0)
                            .accessibilityHidden(page != slide)
                    }
                }
            } else {
                Text(Self.caption(for: slide))
            }
        }
        .font(.posBodyMediumRegular())
        .foregroundStyle(Color.posOnSurface)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    func actionButton(reservingHeight: Bool) -> some View {
        let showsSettingsAction = slide.action == .openSettings
        return VStack(spacing: metrics.spacing.small) {
            if reservingHeight || showsSettingsAction {
                Text(Localization.settingsDestination)
                    .font(.posCaptionRegular)
                    .foregroundStyle(Color.posOnSurfaceVariantHighest)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(showsSettingsAction ? 1 : 0)
                    .accessibilityHidden(!showsSettingsAction)
            }
            // Fixed layouts reserve both actions so Done cannot resize the illustration above them.
            ZStack {
                if reservingHeight || showsSettingsAction {
                    Button(Localization.openSettings, action: openSettings)
                        .buttonStyle(POSOutlinedButtonStyle(size: .normal))
                        .accessibilityIdentifier("pos-guided-access-open-settings")
                        .opacity(showsSettingsAction ? 1 : 0)
                        .allowsHitTesting(showsSettingsAction)
                        .accessibilityHidden(!showsSettingsAction)
                }
                if reservingHeight || !showsSettingsAction {
                    Button(Localization.done, action: close)
                        .buttonStyle(POSFilledButtonStyle(size: .normal))
                        .accessibilityIdentifier("pos-guided-access-done")
                        .opacity(showsSettingsAction ? 0 : 1)
                        .allowsHitTesting(!showsSettingsAction)
                        .accessibilityHidden(showsSettingsAction)
                }
            }
        }
    }

    func arrow(to target: POSGuidedAccessGuideSlide?, icon: String, label: String) -> some View {
        Button(action: {
            show(target)
        }, label: {
            Text(Image(systemName: icon))
                .font(.posButtonSymbolLarge)
                .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
                .foregroundStyle(Color.posOnSurface)
                .frame(width: Constants.arrowSize, height: Constants.arrowSize)
                .contentShape(Rectangle())
        })
        .accessibilityLabel(label)
        .opacity(target == nil ? 0 : 1)
        .disabled(target == nil)
        .accessibilityHidden(target == nil)
    }

    func show(_ target: POSGuidedAccessGuideSlide?) {
        guard let target else {
            return
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: Constants.slideDuration)) {
            guide.slide = target
        }
    }

    func swipe(_ drag: DragGesture.Value) {
        guard abs(drag.translation.width) > abs(drag.translation.height) else {
            return
        }
        let movesForward = (drag.translation.width < 0) == (layoutDirection == .leftToRight)
        show(movesForward ? slide.next : slide.previous)
    }

    static func caption(for slide: POSGuidedAccessGuideSlide) -> String {
        switch slide {
        case .openSettings: Localization.openSettingsCaption
        case .turnOn: Localization.turnOnCaption
        case .start: Localization.startCaption
        }
    }

    enum Constants {
        static let illustrationAreaSize = CGSize(width: 447, height: 320)
        static let maximumCompactScale: CGFloat = 1.25
        static let minimumIllustrationHeight: CGFloat = 180
        static let arrowSize = POSHeaderLayoutConstants.compactBackButtonSize
        static let swipeDistance: CGFloat = 24
        static let slideDuration: TimeInterval = 0.35
    }
}

extension POSGuidedAccessGuideView {
    /// A phone in compact width shows itself, in the proportions of its screen. Regular width is a tablet or an unfolded
    /// iPhone Duo, where split views show both columns, and a tablet in compact width is still a tablet.
    private static func illustrationDevice(idiom: UIUserInterfaceIdiom, isCompact: Bool, parentSize: CGSize) -> POSGuidedAccessIllustration.Device {
        guard idiom == .phone, isCompact, parentSize.width > 0 else {
            return .pad
        }
        return .phone(heightRatio: parentSize.height / parentSize.width)
    }

    enum Localization {
        static let title = NSLocalizedString("pos.guidedAccessGuide.title", value: "Set up Guided Access",
                                             comment: "Title of the guide that explains how to turn on iOS Guided Access.")
        static let openSettingsCaption = NSLocalizedString("pos.guidedAccessGuide.settingsPath.caption",
                                                           value: "In Settings, go to Accessibility → Guided Access.",
                                                           comment: "First step of the Guided Access guide. Names the path in the iOS Settings app.")
        static let turnOnCaption = NSLocalizedString("pos.guidedAccessGuide.separatePasscode.caption",
                                                     value: "Turn on Guided Access and set its passcode. This is separate from your POS PIN.",
                                                     comment: "Second step of the Guided Access guide.")
        static let startCaption = NSLocalizedString("pos.guidedAccessGuide.startSession.caption",
                                                    value: "Return to POS. Triple-click the side, top, or Home button, " +
                                                           "choose Guided Access if asked, then tap Start.",
                                                    comment: "Last step of the Guided Access guide.")
        static let openSettings = NSLocalizedString("pos.guidedAccessGuide.openSettings", value: "Open Settings",
                                                    comment: "Button in the Guided Access guide that opens the iOS Settings app.")
        static let settingsDestination = NSLocalizedString("pos.guidedAccessGuide.returnToMainSettingsHint",
                                                            value: "If Settings opens to Woo, go back to the main iOS Settings screen.",
                                                            comment: "Explains that Settings may open this app's page, requiring Back navigation first.")
        static let done = NSLocalizedString("pos.guidedAccessGuide.done", value: "Done", comment: "Button that closes the Guided Access guide.")
        static let close = NSLocalizedString("pos.guidedAccessGuide.close", value: "Close",
                                             comment: "Accessibility label of the button that closes the Guided Access guide.")
        static let previous = NSLocalizedString("pos.guidedAccessGuide.previous", value: "Previous step",
                                                comment: "Accessibility label of the arrow that shows the previous step of the Guided Access guide.")
        static let next = NSLocalizedString("pos.guidedAccessGuide.next", value: "Next step",
                                            comment: "Accessibility label of the arrow that shows the next step of the Guided Access guide.")
    }
}

#if DEBUG
#Preview("Guide on iPad", traits: .landscapeLeft) {
    POSGuidedAccessGuideView(guide: POSGuidedAccessGuide(), close: {}, openSettings: {})
        .background(Color.posSurfaceBright)
        .posPreviewModalParentSize()
        .environmentObject(POSModalManager())
}

#Preview("Last slide on phone, dark") {
    POSGuidedAccessGuideView(guide: POSGuidedAccessGuide(slide: .start), close: {}, openSettings: {})
        .posPreviewSmallestPhone()
        .background(Color.posSurfaceBright)
        .environmentObject(POSModalManager())
        .preferredColorScheme(.dark)
}
#endif
