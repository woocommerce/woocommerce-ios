import SwiftUI
import Kingfisher
import StoreDesignSystem
import Yosemite
import struct WooFoundation.ScrollableVStack

/// Full-screen check of a WordPress.com login link: shows the account the link is for and asks the merchant to confirm it.
struct MagicLinkLoginView: View {
    let viewModel: MagicLinkLoginViewModel

    var body: some View {
        MagicLinkLoginContentView(state: viewModel.state,
                                  onLogIn: viewModel.logIn,
                                  onRetry: viewModel.retry,
                                  onCancel: viewModel.cancel)
            .task(id: ObjectIdentifier(viewModel)) {
                viewModel.start()
            }
            .navigationBarBackButtonHidden()
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}

/// The screen for each state of the check. Takes plain values so previews can show any state.
struct MagicLinkLoginContentView: View {
    let state: MagicLinkLoginViewModel.State
    let onLogIn: () -> Void
    let onRetry: () -> Void
    let onCancel: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: StoreSpacing.s6) {
            ScrollableVStack(padding: StorePadding.p6) {
                content
            }
            VStack(spacing: StoreSpacing.s4) {
                switch state {
                case .checking:
                    EmptyView()
                case .confirmation:
                    StoreButton(Localization.logIn, variant: .filled, size: .medium, isFullWidth: true, action: onLogIn)
                case .failed:
                    StoreButton(Localization.retry, variant: .filled, size: .medium, isFullWidth: true, action: onRetry)
                case .expired:
                    StoreButton(Localization.ok, variant: .filled, size: .medium, isFullWidth: true, action: onCancel)
                }
                if state != .expired {
                    StoreButton(Localization.cancel, variant: .outlined, size: .medium, isFullWidth: true, action: onCancel)
                }
            }
            .padding(StorePadding.p6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.storeSurface)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .checking:
            VStack(spacing: StoreSpacing.s6) {
                ProgressView()
                message(title: Localization.checkingTitle)
            }
        case let .confirmation(account):
            // At accessibility sizes the card would fall below the visible area, so it comes before the explanation.
            VStack(spacing: StoreSpacing.s6) {
                heading(Localization.confirmationTitle)
                if dynamicTypeSize.isAccessibilitySize {
                    AccountCard(account: account)
                    paragraph(Localization.confirmationBody)
                } else {
                    paragraph(Localization.confirmationBody)
                    AccountCard(account: account)
                }
            }
        case .expired:
            VStack(spacing: StoreSpacing.s6) {
                warningIcon
                message(title: Localization.expiredTitle, body: Localization.expiredBody)
            }
        case .failed:
            VStack(spacing: StoreSpacing.s6) {
                warningIcon
                message(title: Localization.failedTitle, body: Localization.failedBody)
            }
        }
    }

    private var warningIcon: some View {
        Image(systemName: "exclamationmark.triangle")
            .resizable()
            .scaledToFit()
            .frame(width: Constants.iconSize, height: Constants.iconSize)
            .foregroundStyle(Color.storeError)
            .accessibilityHidden(true)
    }

    private func message(title: String, body: String? = nil) -> some View {
        VStack(spacing: StoreSpacing.s4) {
            heading(title)
            if let body {
                paragraph(body)
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .storeTextStyle(.headlineSmall.strong)
            .foregroundStyle(Color.storeOnSurface)
            .multilineTextAlignment(.center)
            .accessibilityAddTraits(.isHeader)
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .storeTextStyle(.bodyLarge)
            .foregroundStyle(Color.storeOnSurfaceVariant)
            .multilineTextAlignment(.center)
    }

    private enum Constants {
        static let iconSize: CGFloat = 88
    }
}

/// The account a link is for: avatar, then the email (or `@username` when there is no email), then the other name.
private struct AccountCard: View {
    let account: Account

    var body: some View {
        HStack(alignment: .center, spacing: StoreSpacing.s4) {
            KFImage(account.gravatarUrl.flatMap(URL.init(string:)))
                .placeholder { Image(uiImage: .gravatarPlaceholderImage).resizable() }
                .resizable()
                .frame(width: Constants.avatarSize, height: Constants.avatarSize)
                .clipShape(Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: StoreSpacing.s1) {
                // Email and usernames are left-to-right in every language, so they are isolated from the surrounding text direction.
                Text(isolatedLTR(primaryLine))
                    .storeTextStyle(.bodyLarge.strong)
                    .foregroundStyle(Color.storeOnSurface)
                    .fixedSize(horizontal: false, vertical: true)
                if let name = nameLine {
                    Text(name)
                        .storeTextStyle(.bodyMedium)
                        .foregroundStyle(Color.storeOnSurfaceVariant)
                }
                if let username = usernameLine {
                    Text(isolatedLTR(username))
                        .storeTextStyle(.bodyMedium)
                        .foregroundStyle(Color.storeOnSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(StorePadding.p4)
        .frame(maxWidth: .infinity)
        .overlay(RoundedRectangle(cornerRadius: StoreRadius.medium)
            .strokeBorder(Color.storeOutlineVariant, lineWidth: StoreStrokeWidth.regular))
        .accessibilityElement(children: .combine)
    }

    private var hasEmail: Bool {
        account.email.isNotEmpty
    }

    private var primaryLine: String {
        hasEmail ? account.email : "@" + account.username
    }

    private var nameLine: String? {
        let name = account.displayName
        guard name.isNotEmpty, !isSame(name, account.email), !isSame(name, account.username) else {
            return nil
        }
        return name
    }

    /// Shown under the email. When there is no email, `@username` is already the main line.
    private var usernameLine: String? {
        guard hasEmail, !isSame(account.username, account.email) else {
            return nil
        }
        return "@" + account.username
    }

    private func isSame(_ first: String, _ second: String) -> Bool {
        first.caseInsensitiveCompare(second) == .orderedSame
    }

    private func isolatedLTR(_ text: String) -> String {
        "\u{2066}" + text + "\u{2069}"
    }

    private enum Constants {
        static let avatarSize: CGFloat = 48
    }
}

#Preview("Confirmation") {
    MagicLinkLoginContentView(state: .confirmation(Account(userID: 1,
                                                           displayName: "Merchant Name",
                                                           email: "merchant@example.com",
                                                           username: "merchant",
                                                           gravatarUrl: nil)),
                              onLogIn: {},
                              onRetry: {},
                              onCancel: {})
}

#Preview("Failed") {
    MagicLinkLoginContentView(state: .failed, onLogIn: {}, onRetry: {}, onCancel: {})
}

private extension MagicLinkLoginContentView {
    enum Localization {
        static let checkingTitle = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.checking.title",
            value: "Checking login link…",
            comment: "Shown while the account of a WordPress.com login link is being checked")
        static let confirmationTitle = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.confirmation.title",
            value: "Log in with this account?",
            comment: "Title asking the merchant to confirm the WordPress.com account of a login link")
        static let confirmationBody = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.confirmation.body",
            value: "You opened a login link for this WordPress.com account. If you didn't request this link, tap Cancel.",
            comment: "Explains that a login link belongs to the account shown, and what to do if the merchant did not request it")
        static let expiredTitle = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.expired.title",
            value: "This login link has expired",
            comment: "Title shown when a WordPress.com login link is no longer valid")
        static let expiredBody = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.expired.body",
            value: "Please request a new one.",
            comment: "Asks the merchant to request a new WordPress.com login link")
        static let failedTitle = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.failed.title",
            value: "Couldn't check this login link",
            comment: "Title shown when the account of a WordPress.com login link could not be loaded")
        static let failedBody = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.failed.body",
            value: "There was some trouble fetching your account. You can retry now or close and try again later.",
            comment: "Explains that the account of a login link could not be fetched, and that the merchant can retry")
        static let logIn = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.logIn.button",
            value: "Log in",
            comment: "Button that logs in with the account of a WordPress.com login link")
        static let cancel = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.cancel.button",
            value: "Cancel",
            comment: "Button that closes the check of a WordPress.com login link without logging in")
        static let ok = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.ok.button",
            value: "OK",
            comment: "Button that closes the message saying a WordPress.com login link has expired")
        static let retry = NSLocalizedString(
            "com.woocommerce.magicLinkLogin.retry.button",
            value: "Retry",
            comment: "Button that checks the account of a WordPress.com login link again")
    }
}
