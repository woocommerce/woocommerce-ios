import SwiftUI
import WebKit

/// Plays the POS sale video, which `POSOnboardingVideoPlayer` loads ahead of time.
struct POSOnboardingVideoView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.posMetrics) private var metrics

    @State private var dragOffset: CGFloat = 0

    let player: POSOnboardingVideoPlayer

    var body: some View {
        VStack(spacing: metrics.spacing.none) {
            POSModalCloseButton(accessibilityIdentifier: "pos-onboarding-video-close-button",
                                foregroundColor: .white,
                                closeAction: { dismiss() })
                .posPadding(\.medium)

            POSYouTubeEmbedView(player: player)
        }
        .background(Color.black.ignoresSafeArea())
        .offset(y: dragOffset)
        // Full screen covers have no swipe to dismiss, so this restores the sheet's swipe down.
        .simultaneousGesture(swipeDownToDismiss)
        .onAppear {
            player.play()
        }
        .onDisappear {
            player.pause()
        }
    }

    private var swipeDownToDismiss: some Gesture {
        DragGesture(minimumDistance: Constants.minimumDragDistance)
            .onChanged { value in
                dragOffset = max(value.translation.height, 0)
            }
            .onEnded { value in
                if value.predictedEndTranslation.height > Constants.dismissDistance {
                    dismiss()
                } else {
                    withAnimation(.spring) {
                        dragOffset = 0
                    }
                }
            }
    }

    private enum Constants {
        static let minimumDragDistance: CGFloat = 20
        static let dismissDistance: CGFloat = 200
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
    POSOnboardingVideoView(player: POSOnboardingVideoPlayer(embedURL: POSConstants.URLs.pointOfSaleOnboardingVideo.asURL()))
}
#endif
