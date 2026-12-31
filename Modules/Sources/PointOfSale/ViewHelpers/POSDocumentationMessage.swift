import SwiftUI

enum POSDocumentationMessage {
    static func make(_ format: String, url: URL) -> AttributedString {
        let linkText = Localization.visitDocumentation
        var message = AttributedString(String.localizedStringWithFormat(format, linkText))
        guard let range = message.range(of: linkText) else { return message }
        message[range].link = url
        message[range].underlineStyle = .single
        return message
    }

    private enum Localization {
        static let visitDocumentation = NSLocalizedString(
            "pos.barcodeInfoModal.productSetup.linkText",
            value: "visit the documentation",
            comment: "Link text in “For more details %1$@.” in barcode scanner setup and Security settings."
        )
    }
}
