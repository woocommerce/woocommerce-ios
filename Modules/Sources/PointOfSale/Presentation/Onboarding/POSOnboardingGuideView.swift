import SwiftUI
import WooFoundation

/// Full-screen guide shown when POS opens, until the merchant first gets into POS on this device.
/// It has no close button: the merchant either enters or exits POS.
struct POSOnboardingGuideView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posLayoutScale) private var layoutScale
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State var currentPage = 0
    @State private var pageHeight: CGFloat = 0
    @State private var isShowingVideo = false
    @State private var videoPlayer = POSOnboardingVideoPlayer(embedURL: POSConstants.URLs.pointOfSaleOnboardingVideo(isPhone: Self.isPhone).asURL())

    let model: POSOnboardingGuideModel
    let onExit: () -> Void

    var body: some View {
        VStack(spacing: metrics.spacing.none) {
            TabView(selection: $currentPage) {
                ForEach(steps.indices, id: \.self) { index in
                    POSOnboardingGuideStepView(step: steps[index], pageHeight: pageHeight, onPlayVideo: playVideo)
                        .scrollVerticallyIfNeeded()
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { pageHeight = $0 }

            POSPageIndicator(pageCount: steps.count,
                             currentPage: $currentPage,
                             accessibilityPageName: { steps[$0].title })
                // The top gap keeps scrolled text from running into the dots.
                .posPadding(.top, \.medium)
                .posPadding(.bottom, \.xLarge)

            // Stacked on every device, as in the design.
            VStack(spacing: metrics.spacing.medium) {
                Button(Localization.startSelling) {
                    model.startSellingTapped(on: currentStep)
                }
                .buttonStyle(POSFilledButtonStyle(size: .normal))
                .accessibilityIdentifier("pos-onboarding-guide-start-selling-button")

                Button {
                    model.exitTapped(on: currentStep)
                    onExit()
                } label: {
                    Text(Localization.exit)
                        .foregroundStyle(Color.posPrimary)
                }
                .buttonStyle(POSTextButtonStyle(size: .normal))
                .accessibilityIdentifier("pos-onboarding-guide-exit-button")
            }
            .posStatusButtonsWidth(addsHorizontalPadding: false)
            .posBottomButtonPadding()
        }
        // A landscape phone is wide enough for POS's regular scale, which is too large for its short screen.
        .environment(\.posLayoutScale, verticalSizeClass == .compact ? .compact : layoutScale)
        .background(Color.posSurfaceBright.ignoresSafeArea())
        .interactiveDismissDisabled()
        .posFullScreenCover(isPresented: $isShowingVideo) {
            POSOnboardingVideoView(player: videoPlayer)
        }
        .onAppear {
            videoPlayer.preload()
            model.stepViewed(currentStep)
        }
        .onChange(of: currentPage) {
            model.stepViewed(currentStep)
        }
    }

    private static let isPhone = UIDevice.current.userInterfaceIdiom == .phone

    private let steps = POSOnboardingGuideStep.all(isPhone: isPhone)

    private var currentStep: POSOnboardingGuideStep { steps[currentPage] }

    private func playVideo() {
        model.videoTapped(on: currentStep)
        isShowingVideo = true
    }
}

private struct POSOnboardingGuideStepView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var textHeight: CGFloat = 0

    let step: POSOnboardingGuideStep
    let pageHeight: CGFloat
    let onPlayVideo: () -> Void

    /// On short screens the thumbnail shrinks, so the button below the text stays visible without scrolling.
    private var videoThumbnailHeight: CGFloat {
        let availableHeight = pageHeight - textHeight - metrics.spacing.xxLarge - 2 * metrics.padding.medium
        return metrics.onboardingGuideVideoThumbnailHeight(availableHeight: availableHeight,
                                                           isVerticallyCompact: verticalSizeClass == .compact)
    }

    private var illustrationHeight: CGFloat {
        metrics.onboardingGuideIllustrationHeight(isVerticallyCompact: verticalSizeClass == .compact)
    }
    @ScaledMetric private var textMinHeight: CGFloat = POSMetrics.onboardingGuideTextMinHeight

    var body: some View {
        VStack(spacing: metrics.spacing.xxLarge) {
            if step.hasVideo {
                POSOnboardingGuideVideoThumbnail(image: step.illustration, action: onPlayVideo)
                    .frame(maxHeight: videoThumbnailHeight)
            } else {
                step.illustration.decorativeImage
                    .resizable()
                    .scaledToFit()
                    .frame(height: illustrationHeight)
            }

            VStack(spacing: metrics.spacing.xxLarge) {
                VStack(spacing: metrics.spacing.large) {
                    Text(step.title)
                        .font(.posHeadingBold)
                        .foregroundStyle(Color.posOnSurface)
                        .accessibilityAddTraits(.isHeader)

                    Text(step.message)
                        .font(.posBodyLargeRegular())
                        .foregroundStyle(Color.posOnSurfaceVariantHighest)
                }
                .multilineTextAlignment(.center)
                // Without this, pages reached by swiping on iPad can squeeze the text into "…" at large text sizes
                // instead of letting the page scroll.
                .fixedSize(horizontal: false, vertical: true)

                if step.hasVideo {
                    POSOnboardingGuideSeeHowItWorksButton(action: onPlayVideo)
                }
            }
            .frame(minHeight: textMinHeight, alignment: .top)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { textHeight = $0 }
            .posPadding(.horizontal, \.xxLarge)
        }
        .onboardingGuideContentWidth(isRegularScale: metrics == .regular)
        .posPadding(.vertical, \.medium)
    }
}

private extension View {
    /// On tablets the text uses the full width, as in the design, so short copy stays on one line.
    /// On phones it shares the buttons' column, so it's centred on their axis.
    @ViewBuilder
    func onboardingGuideContentWidth(isRegularScale: Bool) -> some View {
        if isRegularScale {
            frame(maxWidth: .infinity)
        } else {
            posStatusButtonsWidth()
        }
    }
}

private struct POSOnboardingGuideVideoThumbnail: View {
    let image: PointOfSaleAssets
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            image.decorativeImage
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: POSCornerRadiusStyle.large.value))
        }
        .buttonStyle(.posPlain)
        // The button below the text does the same.
        .accessibilityHidden(true)
    }
}

/// Opens a video of a sale.
private struct POSOnboardingGuideSeeHowItWorksButton: View {
    @Environment(\.posMetrics) private var metrics

    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: metrics.spacing.small) {
                Image(systemName: "play.fill")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(Localization.title)
            }
            .font(.posBodySmallBold())
            .foregroundStyle(Color.posPrimary)
            // The button is a single line of text, so this grows its tap area to at least 44 points tall.
            .padding(metrics.padding.large)
            .contentShape(Rectangle())
        }
        .buttonStyle(.posPlain)
        // Doesn't affect the layout: only the tap area grows.
        .padding(-metrics.padding.large)
        .accessibilityLabel(Localization.accessibilityLabel)
    }

    private enum Localization {
        static let title = NSLocalizedString(
            "pos.onboardingGuide.seeHowItWorks.title",
            value: "See how it works",
            comment: "Button on the first step of the POS onboarding guide that opens a video of a sale."
        )
        static let accessibilityLabel = NSLocalizedString(
            "pos.onboardingGuide.seeHowItWorks.accessibilityLabel",
            value: "See how it works: watch a video of a sale",
            comment: "Accessibility label of the See how it works button on the first step of the POS onboarding guide. It opens a video of a sale."
        )
    }
}

private extension POSOnboardingGuideView {
    enum Localization {
        static let startSelling = NSLocalizedString(
            "pos.onboardingGuide.startSellingButton",
            value: "Start selling in person",
            comment: "Primary button in the POS onboarding guide. Closes the guide and opens POS."
        )
        static let exit = NSLocalizedString(
            "pos.onboardingGuide.exitButton",
            value: "Exit POS",
            comment: "Secondary button in the POS onboarding guide. Leaves POS."
        )
    }
}

#if DEBUG
@MainActor
private func onboardingGuidePreview(page: Int) -> some View {
    POSOnboardingGuideView(currentPage: page,
                           model: POSOnboardingGuideModel(siteID: 1,
                                                          featureFlags: EmptyPOSFeatureFlags(),
                                                          preferences: POSOnboardingGuidePreferences(),
                                                          analytics: EmptyPOSAnalytics()),
                           onExit: {})
        // POS provides this at its root; the video's full screen cover needs it.
        .environmentObject(POSFullScreenCoverManager())
        .posPreviewSmallestPhone()
}

#Preview("Step 1") {
    onboardingGuidePreview(page: 0)
}

#Preview("Step 3, dark") {
    onboardingGuidePreview(page: 2)
        .preferredColorScheme(.dark)
}

#Preview("Accessibility text") {
    onboardingGuidePreview(page: 0)
        .dynamicTypeSize(.accessibility3)
}
#endif
