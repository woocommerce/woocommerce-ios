import SwiftUI
import PointOfSale
import struct WooFoundation.ScrollableVStack

struct InPersonPaymentsLoading: View {
    @Environment(\.posModalHasHeader) private var isInPOSModal

    var body: some View {
        ScrollableVStack {
            Spacer()

            VStack(alignment: .center, spacing: 42) {
                if !isInPOSModal {
                    Text(Localization.title)
                        .font(.headline)
                }
                Image(uiImage: .paymentsLoading)
                Text(Localization.message)
                    .font(.callout)
            }
            .multilineTextAlignment(.center)

            Spacer()
        }
        .posModalStepTitle(Localization.title)
    }
}

private enum Localization {
    static let title = NSLocalizedString(
        "Connecting to your account",
        comment: "Title when checking if WooPayments is supported"
    )

    static let message = NSLocalizedString(
        "Please wait",
        comment: "Message when checking if WooPayments is supported"
    )
}

struct InPersonPaymentsLoading_Previews: PreviewProvider {
    static var previews: some View {
        InPersonPaymentsLoading()
    }
}
