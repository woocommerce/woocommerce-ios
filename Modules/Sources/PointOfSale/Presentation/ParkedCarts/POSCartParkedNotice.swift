import SwiftUI

/// Confirms a park. The cart shows it on iPad; on phone the dashboard shows it, because the cart sheet closes to park.
struct POSCartParkedNotice: View {
    var body: some View {
        POSNoticeView<EmptyView>(title: Localization.cartParkedNotice,
                                 icon: Image(systemName: "checkmark.circle"))
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier("pos-cart-parked-notice")
    }
}

extension View {
    /// Hides the cart parked notice a short time after it appears.
    func posHidesCartParkedNotice(_ isShowing: Binding<Bool>) -> some View {
        task(id: isShowing.wrappedValue) {
            guard isShowing.wrappedValue else { return }
            do {
                try await Task.sleep(for: POSCartParkedNotice.Constants.duration)
            } catch {
                return
            }
            isShowing.wrappedValue = false
        }
    }
}

private extension POSCartParkedNotice {
    enum Constants {
        static let duration: Duration = .seconds(2.5)
    }

    enum Localization {
        static let cartParkedNotice = NSLocalizedString(
            "pos.parkedCarts.cartParkedNotice",
            value: "Cart parked",
            comment: "Short notice shown in the Point of Sale after the cart was parked.")
    }
}
