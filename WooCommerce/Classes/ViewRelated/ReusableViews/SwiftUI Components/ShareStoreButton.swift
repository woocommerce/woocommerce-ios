import SwiftUI

/// Toolbar button that opens the share sheet with the store address.
struct ShareStoreButton: View {
    let url: URL
    let onTap: () -> Void

    var body: some View {
        ShareLink(item: url) {
            Image(systemName: "square.and.arrow.up")
        }
        .accessibilityLabel(DashboardView.Localization.ShareStoreCard.shareButtonLabel)
        // ShareLink has no tap callback, so the tap is tracked with a simultaneous gesture.
        .simultaneousGesture(TapGesture().onEnded(onTap))
    }
}
