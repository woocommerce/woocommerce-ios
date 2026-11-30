import SwiftUI
import WebKit

/// Plays the POS sale video, which `POSOnboardingVideoPlayer` loads ahead of time.
struct POSOnboardingVideoView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.posMetrics) private var metrics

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
        .onAppear {
            player.play()
        }
        .onDisappear {
            player.pause()
        }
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
