import SwiftUI
import WebKit

/// Plays the POS sale video, which `POSOnboardingVideoPlayer` loads ahead of time.
struct POSOnboardingVideoView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.posMetrics) private var metrics

    @State private var dragOffset: CGFloat = 0
    @State private var isLoading = false

    let player: POSOnboardingVideoPlayer

    var body: some View {
        VStack(spacing: metrics.spacing.none) {
            POSModalCloseButton(accessibilityIdentifier: "pos-onboarding-video-close-button",
                                foregroundColor: .white,
                                closeAction: { dismiss() })
                .posPadding(\.medium)

            POSYouTubeEmbedView(player: player)
                // Behind the web view, which is transparent until YouTube draws its player over the spinner.
                .background {
                    if isLoading {
                        ProgressView()
                            .progressViewStyle(POSProgressViewStyle(size: Constants.spinnerSize, lineWidth: Constants.spinnerLineWidth))
                    }
                }
                .onReceive(player.webView.publisher(for: \.isLoading)) { isLoading = $0 }
        }
        .background(Color.black.ignoresSafeArea())
        .offset(y: dragOffset)
        // Full screen covers have no swipe to dismiss, so this restores the sheet's swipe down.
        .simultaneousGesture(swipeDownToDismiss)
        .onDisappear {
            player.stop()
        }
    }

    private var swipeDownToDismiss: some Gesture {
        DragGesture(minimumDistance: Constants.minimumDragDistance)
            .onChanged { value in
                dragOffset = isMostlyVertical(value.translation) ? max(value.translation.height, 0) : 0
            }
            .onEnded { value in
                if isMostlyVertical(value.translation) && value.predictedEndTranslation.height > Constants.dismissDistance {
                    dismiss()
                } else {
                    withAnimation(.spring) {
                        dragOffset = 0
                    }
                }
            }
    }

    /// Ignores sideways drags, like scrubbing the player's seek bar, so they don't close the video.
    private func isMostlyVertical(_ translation: CGSize) -> Bool {
        abs(translation.width) * 2 < translation.height
    }

    private enum Constants {
        static let minimumDragDistance: CGFloat = 20
        static let dismissDistance: CGFloat = 200
        static let spinnerSize: CGFloat = 48
        static let spinnerLineWidth: CGFloat = 12
    }
}

private struct POSYouTubeEmbedView: UIViewRepresentable {
    let player: POSOnboardingVideoPlayer

    func makeUIView(context: Context) -> WKWebView {
        player.webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}

#if DEBUG
#Preview {
    POSOnboardingVideoView(player: POSOnboardingVideoPlayer(embedURL: POSConstants.URLs.pointOfSaleOnboardingVideo(isPhone: true).asURL()))
}
#endif
