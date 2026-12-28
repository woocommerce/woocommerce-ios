import Foundation
import enum NetworkingCore.DotcomError
import enum NetworkingCore.NetworkError
import class Networking.AlamofireNetwork
import struct WordPressAuthenticator.MagicLinkRequest
import struct Yosemite.Account
import enum Yosemite.Credentials
import enum Yosemite.JetpackConnectionAction
import protocol Yosemite.StoresManager
import protocol WooFoundation.Analytics

@MainActor
@Observable
final class MagicLinkLoginViewModel {
    enum State: Equatable {
        case checking
        /// The link is for `Account`, and the merchant has to confirm it.
        case confirmation(Account)
        case expired
        case failed
    }

    enum Outcome: Equatable {
        /// `isRequestedAccount` tells whether the store address saved with the request should be used.
        case logIn(isRequestedAccount: Bool)
        case cancelled
    }

    private(set) var state: State = .checking

    private let token: String
    private let request: MagicLinkRequest?
    private let stores: StoresManager
    private let analytics: Analytics
    private let now: () -> Date
    private let onOutcome: (Outcome) -> Void

    private var hasStarted = false
    private var hasFinished = false
    private var isRequestedAccount = false

    init(token: String,
         request: MagicLinkRequest?,
         stores: StoresManager = ServiceLocator.stores,
         analytics: Analytics = ServiceLocator.analytics,
         now: @escaping () -> Date = { Date() },
         onOutcome: @escaping (Outcome) -> Void) {
        self.token = token
        self.request = request
        self.stores = stores
        self.analytics = analytics
        self.now = now
        self.onOutcome = onOutcome
    }

    func start() {
        guard !hasStarted else {
            return
        }
        hasStarted = true
        analytics.track(.loginMagicLinkInterceptScreenViewed)
        loadAccount()
    }

    func retry() {
        guard state == .failed else {
            return
        }
        analytics.track(.loginMagicLinkInterceptRetryTapped)
        state = .checking
        loadAccount()
    }

    func logIn() {
        guard case .confirmation = state else {
            return
        }
        signIn()
    }

    func cancel() {
        finish(.cancelled)
    }

    private func loadAccount() {
        let network = AlamofireNetwork(credentials: Credentials(authToken: token), selectedSite: nil, appPasswordSupportState: nil)
        stores.dispatch(JetpackConnectionAction.loadWPComAccount(network: network) { [weak self] result in
            // The store may drop a reply after a newer lookup started, so this never waits on a continuation.
            Task { @MainActor in
                self?.handleAccountResult(result)
            }
        })
    }

    private func handleAccountResult(_ result: Result<Account, Error>) {
        guard !hasFinished else {
            return
        }
        switch result {
        case .failure(let error):
            state = Self.isExpiredLink(error) ? .expired : .failed
            analytics.track(.loginMagicLinkFetchAccountFailed, withError: error)
        case .success(let account):
            if let request, account.matches(requestedAccount: request.account) {
                isRequestedAccount = true
                // A request dated in the future (the clock changed) asks instead of signing in.
                if (0..<Constants.autoLoginInterval).contains(now().timeIntervalSince(request.timestamp)) {
                    return signIn()
                }
            }
            state = .confirmation(account)
            analytics.track(.loginMagicLinkAccountConfirmationShown)
        }
    }

    private func signIn() {
        // Someone may have signed in while the link was being checked. The link must not replace that session.
        guard !stores.isAuthenticated else {
            return finish(.cancelled)
        }
        finish(.logIn(isRequestedAccount: isRequestedAccount))
    }

    private func finish(_ outcome: Outcome) {
        guard !hasFinished else {
            return
        }
        hasFinished = true
        onOutcome(outcome)
    }

    private static func isExpiredLink(_ error: Error) -> Bool {
        switch error {
        case DotcomError.invalidToken, DotcomError.unauthorized:
            return true
        case let DotcomError.unknown(code, _, _):
            return Constants.expiredErrorCodes.contains(code)
        case let networkError as NetworkError:
            guard let statusCode = networkError.responseCode else {
                return false
            }
            return Constants.expiredStatusCodes.contains(statusCode)
        default:
            return false
        }
    }
}

private extension MagicLinkLoginViewModel {
    enum Constants {
        /// A link for the requested account signs in without a question within this time after the request.
        static let autoLoginInterval: TimeInterval = 15 * 60
        static let expiredErrorCodes = ["authorization_required", "access_denied"]
        static let expiredStatusCodes = [401, 403]
    }
}
