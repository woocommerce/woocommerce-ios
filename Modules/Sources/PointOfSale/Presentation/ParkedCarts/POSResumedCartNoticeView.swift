import SwiftUI

/// Shows a problem the cart found with a resume after the saved carts list closed.
struct POSResumedCartNoticeView: View {
    let notice: POSResumedCartNotice
    let onDismiss: () -> Void

    var body: some View {
        POSNoticeView<EmptyView>(title: title,
                                 icon: Image(systemName: "exclamationmark.triangle"),
                                 style: .alertLowest,
                                 onDismiss: onDismiss)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier("pos-cart-resumed-cart-notice")
    }

    private var title: String {
        switch notice {
        case .saveCurrentCartFailed: Localization.saveCurrentCartFailed
        case .alreadyGone: Localization.alreadyGone
        case .notRemoved: Localization.notRemoved
        }
    }
}

private extension POSResumedCartNoticeView {
    enum Localization {
        static let saveCurrentCartFailed = NSLocalizedString(
            "pos.savedCarts.resumeNotice.saveCurrentFailed",
            value: "Couldn't save the current cart. Try again.",
            comment: "Notice in the Point of Sale cart when saving the current cart before resuming a saved cart fails, so the saved cart was not resumed."
        )
        static let alreadyGone = NSLocalizedString(
            "pos.savedCarts.resumeNotice.alreadyGone",
            value: "This cart was already resumed or deleted elsewhere.",
            comment: "Notice in the Point of Sale cart when the store no longer has the saved cart that was just resumed, " +
            "because another device or the store admin resumed or deleted it first."
        )
        static let notRemoved = NSLocalizedString(
            "pos.savedCarts.resumeNotice.notRemoved",
            value: "This cart may still show in Saved carts.",
            comment: "Notice in the Point of Sale cart when the app could not confirm that a resumed saved cart was removed from the saved carts list."
        )
    }
}

#if DEBUG
#Preview {
    VStack(spacing: POSMetrics.regular.spacing.small) {
        POSResumedCartNoticeView(notice: .saveCurrentCartFailed, onDismiss: {})
        POSResumedCartNoticeView(notice: .alreadyGone, onDismiss: {})
        POSResumedCartNoticeView(notice: .notRemoved, onDismiss: {})
    }
    .posPadding(\.medium)
}
#endif
