import SwiftUI

/// Tells merchants which receipt printers work with POS before they start the setup.
struct POSCompatiblePrintersNotice: View {
    let onDismiss: () -> Void

    var body: some View {
        POSNoticeView(title: Localization.title,
                      icon: Image(systemName: "info.circle"),
                      onDismiss: onDismiss) {
            Text(Self.message)
        }
    }

    static var message: AttributedString {
        var message = AttributedString(String(format: Localization.messageFormat, Constants.brandName, Constants.platformName))
        for name in [Constants.brandName, Constants.platformName] {
            if let range = message.range(of: name) {
                message[range].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        return message
    }
}

private extension POSCompatiblePrintersNotice {
    enum Constants {
        static let brandName = "Star Micronics"
        static let platformName = "StarXpand™"
    }

    enum Localization {
        static let title = NSLocalizedString(
            "pos.settings.receiptPrinters.compatiblePrinters.title",
            value: "Compatible printers",
            comment: "Title of the notice in Point of Sale settings that explains which receipt printers are supported.")

        static let messageFormat = NSLocalizedString(
            "pos.settings.receiptPrinters.compatiblePrinters.messageFormat",
            value: "Printer support is currently available for compatible %1$@ printers that use the %2$@ platform. "
                + "We're working to expand support to additional printers in the future.",
            comment: "Message of the notice in Point of Sale settings that explains which receipt printers are supported. "
                + "%1$@ is the printer brand, Star Micronics. %2$@ is the brand's software platform, StarXpand™.")
    }
}

#if DEBUG
#Preview {
    POSCompatiblePrintersNotice(onDismiss: {})
        .posPadding(\.medium)
        .background(Color.posSurface)
}
#endif
