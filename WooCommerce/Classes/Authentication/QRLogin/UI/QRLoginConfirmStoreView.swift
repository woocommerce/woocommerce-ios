import SwiftUI
import StoreDesignSystem
import enum WooFoundation.BidirectionalText
import struct WooFoundation.ScrollableVStack

/// Shows the address of the store in the QR code and asks the merchant to accept it before the app contacts that store.
/// The address is never shortened, so the whole host is always readable.
struct QRLoginConfirmStoreView: View {
    let siteAddress: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: StoreSpacing.s6) {
            ScrollableVStack(padding: StorePadding.p6, spacing: StoreSpacing.s6) {
                Text(Localization.title)
                    .storeTextStyle(.headlineSmall.strong)
                    .foregroundStyle(Color.storeOnSurface)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                // At accessibility sizes the address would fall below the visible area, so it comes before the explanation.
                if dynamicTypeSize.isAccessibilitySize {
                    addressCard
                    message
                } else {
                    message
                    addressCard
                }
            }
            VStack(spacing: StoreSpacing.s4) {
                StoreButton(Localization.logIn, variant: .filled, size: .medium, isFullWidth: true, action: onConfirm)
                StoreButton(Localization.cancel, variant: .outlined, size: .medium, isFullWidth: true, action: onCancel)
            }
            .padding(StorePadding.p6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.storeSurface)
    }

    private var message: some View {
        Text(Localization.body)
            .storeTextStyle(.bodyLarge)
            .foregroundStyle(Color.storeOnSurfaceVariant)
            .multilineTextAlignment(.center)
    }

    private var addressCard: some View {
        // Addresses are left-to-right in every language, so they are isolated from the surrounding text direction.
        Text(BidirectionalText.isolateLeftToRight(siteAddress))
            .storeTextStyle(.bodyLarge.strong)
            .foregroundStyle(Color.storeOnSurface)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(StorePadding.p4)
            .overlay(RoundedRectangle(cornerRadius: StoreRadius.medium)
                .strokeBorder(Color.storeOutlineVariant, lineWidth: StoreStrokeWidth.regular))
    }
}

#Preview {
    QRLoginConfirmStoreView(siteAddress: "store.example.com/shop", onConfirm: {}, onCancel: {})
}

private extension QRLoginConfirmStoreView {
    enum Localization {
        static let title = NSLocalizedString(
            "qrLogin.confirmStore.title",
            value: "Log in to this store?",
            comment: "Title asking the merchant to confirm the store address found in a sign-in QR code or link."
        )
        static let body = NSLocalizedString(
            "qrLogin.confirmStore.body",
            value: "Check that this is your store's address. If you don't recognize it, tap Cancel.",
            comment: "Body asking the merchant to check the store address found in a sign-in QR code or link."
        )
        static let logIn = NSLocalizedString(
            "qrLogin.confirmStore.logIn",
            value: "Log in",
            comment: "Button that continues the QR sign-in to the store address on screen."
        )
        static let cancel = NSLocalizedString(
            "qrLogin.confirmStore.cancel",
            value: "Cancel",
            comment: "Button that leaves the QR sign-in without contacting the store."
        )
    }
}
