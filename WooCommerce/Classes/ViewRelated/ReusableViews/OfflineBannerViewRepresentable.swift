import SwiftUI

/// SwiftUI wrapper for UIKit OfflineBannerView
///
struct OfflineBannerViewRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> OfflineBannerView {
        let view = OfflineBannerView(frame: .zero)
        view.backgroundColor = .gray
        return view
    }

    func updateUIView(_ uiView: OfflineBannerView, context: Context) {
        // No updates needed
    }
}
