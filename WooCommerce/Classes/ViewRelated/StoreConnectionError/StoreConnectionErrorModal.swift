import SwiftUI
import Yosemite

/// Tells the merchant that their store can't be reached, or refuses the app, and points them at support.
///
/// The scrim deliberately carries no tap gesture: the problem is on the merchant's site and needs their
/// attention, so the warning is left only through one of its buttons.
///
struct StoreConnectionErrorModal: View {
    let error: StoreConnectionError
    let onContactSupport: () -> Void
    let onLogOut: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(Layout.scrimOpacity)
                .ignoresSafeArea()

            // The card sizes to its content, and only scrolls when the content is taller than the screen,
            // as with the largest accessibility text sizes. A bare ScrollView would fill the whole height.
            ViewThatFits(in: .vertical) {
                content

                ScrollView {
                    content
                }
            }
            .background(Color(.tertiarySystemBackground))
            .cornerRadius(Layout.cornerRadius)
            .shadow(radius: Layout.shadowRadius)
            .padding(Layout.modalPadding)
            .frame(maxWidth: Layout.maxWidth)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Layout.spacing) {
            switch error.reason {
            case .invalidSignature:
                explanation(title: Localization.title, body: Localization.body)
                buttons {
                    Button(Localization.dismiss, action: onDismiss)
                        .buttonStyle(SecondaryButtonStyle())
                }
            case .applicationPasswordRejected(let rejection):
                explanation(title: Localization.rejectedTitle, body: Localization.rejectedBody)
                if let message = rejection.message {
                    storeMessage(message)
                }
                buttons {
                    Button(Localization.logOut, action: onLogOut)
                        .buttonStyle(SecondaryButtonStyle())
                    Button(Localization.dismiss, action: onDismiss)
                        .buttonStyle(LinkButtonStyle())
                }
            }
        }
        .padding(Layout.contentPadding)
    }

    @ViewBuilder
    private func explanation(title: String, body: String) -> some View {
        Text(title)
            .font(.title3)
            .bold()
            .foregroundStyle(Color(.text))
            .fixedSize(horizontal: false, vertical: true)

        Text(body)
            .font(.body)
            .foregroundStyle(Color(.text))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func storeMessage(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: Layout.storeMessageSpacing) {
            Text(Localization.storeMessageLabel)
                .font(.footnote)
                .foregroundStyle(Color(.textSubtle))
                .fixedSize(horizontal: false, vertical: true)

            Text(message)
                .font(.body)
                .foregroundStyle(Color(.text))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func buttons(@ViewBuilder otherActions: () -> some View) -> some View {
        VStack(spacing: Layout.buttonSpacing) {
            Button(Localization.contactSupport, action: onContactSupport)
                .buttonStyle(PrimaryButtonStyle())

            otherActions()
        }
        .padding(.top, Layout.buttonsTopPadding)
    }
}

/// Identifies the store connection warning to the Happiness Engineers picking up the ticket.
///
enum StoreConnectionErrorSupport {
    /// The origin of the support request, matching how the app tags its other support entry points.
    ///
    static let sourceTag = "origin:connection-error"

    static func additionalTags(for error: StoreConnectionError) -> [String] {
        switch error.reason {
        case .invalidSignature:
            // The literal error identifier the Happiness Engineer playbook for this problem keys off. Written
            // out rather than derived from the networking layer, because changing the error we detect must not
            // silently change the tag those tickets are triaged by.
            ["rest_invalid_signature"]
        case .applicationPasswordRejected(let rejection):
            [rejection.code]
        }
    }
}

private extension StoreConnectionErrorModal {
    enum Layout {
        static let scrimOpacity: CGFloat = 0.5
        static let spacing: CGFloat = 16
        static let storeMessageSpacing: CGFloat = 4
        static let buttonSpacing: CGFloat = 8
        static let buttonsTopPadding: CGFloat = 8
        static let contentPadding: CGFloat = 24
        static let modalPadding: CGFloat = 24
        static let cornerRadius: CGFloat = 10
        static let shadowRadius: CGFloat = 10
        static let maxWidth: CGFloat = 480
    }

    enum Localization {
        static let title = NSLocalizedString(
            "storeConnectionError.title",
            value: "Your store can't be reached",
            comment: "Title of the warning shown when the app cannot reach the merchant's store."
        )
        static let body = NSLocalizedString(
            "storeConnectionError.body.v2",
            value: "We're having trouble connecting to your store. This is usually a connection issue on your WordPress site, " +
            "often caused by a security plugin, a recent plugin update, or a Jetpack connection that needs to be refreshed. " +
            "The WooCommerce app can't fix this from your phone.",
            comment: "Explanation shown when the app cannot reach the merchant's store because of a problem on their site."
        )
        static let rejectedTitle = NSLocalizedString(
            "storeConnectionError.applicationPasswordRejected.title",
            value: "Your store rejected the app's sign-in",
            comment: "Title of the warning shown when the store's own rules, such as a security plugin, refuse the app."
        )
        static let rejectedBody = NSLocalizedString(
            "storeConnectionError.applicationPasswordRejected.body",
            value: "Your store's security or login settings rejected the app. This is usually caused by a plugin on your WordPress site. " +
            "Contact support for help, or log out and sign in again.",
            comment: "Explanation shown when the store's own rules, such as a security plugin, refuse the app."
        )
        static let storeMessageLabel = NSLocalizedString(
            "storeConnectionError.applicationPasswordRejected.storeMessageLabel",
            value: "Message from your store",
            comment: "Label above the error message that the store sent when it refused the app."
        )
        static let logOut = NSLocalizedString(
            "storeConnectionError.applicationPasswordRejected.logOut",
            value: "Log out",
            comment: "Title of the button that logs out of a store that refuses the app."
        )
        static let contactSupport = NSLocalizedString(
            "storeConnectionError.contactSupport",
            value: "Contact support",
            comment: "Title of the button that opens the support form from the store connection warning."
        )
        static let dismiss = NSLocalizedString(
            "storeConnectionError.dismiss",
            value: "Dismiss",
            comment: "Title of the button that hides the store connection warning for the current session."
        )
    }
}

#Preview("Invalid signature") {
    StoreConnectionErrorModal(error: .init(siteID: 123, reason: .invalidSignature), onContactSupport: {}, onLogOut: {}, onDismiss: {})
}

#Preview("Application password rejected") {
    let rejection = ApplicationPasswordRejection(code: "invalid_application_credentials", message: "Error: API login for user disabled.")
    StoreConnectionErrorModal(error: .init(siteID: -1, reason: .applicationPasswordRejected(rejection)),
                              onContactSupport: {}, onLogOut: {}, onDismiss: {})
}
