import SwiftUI
import WebKit
import WooFoundation

/// A default view model for authenticated web view
///
final class DefaultAuthenticatedWebViewModel: AuthenticatedWebViewModel {
    let title: String
    let initialURL: URL?

    /// Optional closure for when the web page loads the initial URL successfully.
    let pageLoadHandler: ((URL) -> Void)?

    /// A url to trigger dismissing of the web view.
    let urlToTriggerExit: String?

    /// Closure to determine the action given the redirect URL.
    /// If `urlToTriggerExit` is provided, this closure is triggered only when
    /// a redirect URL matches `urlToTriggerExit`.
    /// Otherwise, the closure is triggered whenever the web view redirects to a new URL.
    let redirectHandler: ((URL) -> Void)?

    /// Optional closure for when a web page fails to load.
    let errorHandler: ((Error) -> Void)?

    private let initialURLHTTPErrorHandler: ((Int) -> Void)?
    @MainActor private var didReceiveInitialURLMainFrameResponse = false

    init(title: String = "",
         initialURL: URL,
         urlToTriggerExit: String? = nil,
         pageLoadHandler: ((URL) -> Void)? = nil,
         redirectHandler: ((URL) -> Void)? = nil,
         errorHandler: ((Error) -> Void)? = nil,
         initialURLHTTPErrorHandler: ((Int) -> Void)? = nil) {
        self.title = title
        self.initialURL = initialURL
        self.urlToTriggerExit = urlToTriggerExit
        self.pageLoadHandler = pageLoadHandler
        self.redirectHandler = redirectHandler
        self.errorHandler = errorHandler
        self.initialURLHTTPErrorHandler = initialURLHTTPErrorHandler
    }

    func handleDismissal() {
        // no-op
    }

    func handleRedirect(for url: URL?) {
        guard let url else {
            return
        }
        guard let urlToTriggerExit else {
            // always trigger `redirectHandler` if `urlToTriggerExit` is not specified.
            redirectHandler?(url)
            return
        }
        if url.absoluteString.contains(urlToTriggerExit) {
            redirectHandler?(url)
        }
    }

    func decidePolicy(for navigationURL: URL) async -> WKNavigationActionPolicy {
        .allow
    }

    @MainActor func decidePolicy(for response: URLResponse, isForMainFrame: Bool) async -> WKNavigationResponsePolicy {
        // Preview routes return to the initial URL; sign-in pages, frames, and linked pages use other URLs.
        guard isForMainFrame,
              let initialURL,
              response.url == initialURL,
              !didReceiveInitialURLMainFrameResponse else {
            return .allow
        }

        didReceiveInitialURLMainFrameResponse = true

        guard let response = response as? HTTPURLResponse,
              !(200..<400).contains(response.statusCode) else {
            return .allow
        }

        initialURLHTTPErrorHandler?(response.statusCode)
        return .allow
    }

    func didFinishNavigation(for url: URL) {
        pageLoadHandler?(url)
    }

    func didFailProvisionalNavigation(with error: Error) {
        errorHandler?(error)
    }
}


// Bridge UIKit `WKWebView` component to SwiftUI for URLs that need authentication on WPCom
struct AuthenticatedWebView: UIViewControllerRepresentable {
    @Environment(\.presentationMode) var presentation
    @Binding var isPresented: Bool {
        didSet {
            if !isPresented {
                presentation.wrappedValue.dismiss()
            }
        }
    }

    let viewModel: AuthenticatedWebViewModel
    private let session: AuthenticatedWebViewController.Session

    init(isPresented: Binding<Bool>,
         viewModel: AuthenticatedWebViewModel) {
        self._isPresented = isPresented
        self.viewModel = viewModel
        self.session = .app
    }

    init(isPresented: Binding<Bool>,
         url: URL,
         session: AuthenticatedWebViewController.Session = .app,
         urlToTriggerExit: String? = nil,
         redirectHandler: ((URL) -> Void)? = nil) {
        self._isPresented = isPresented
        self.session = session
        self.viewModel = DefaultAuthenticatedWebViewModel(initialURL: url,
                                                         urlToTriggerExit: urlToTriggerExit,
                                                         redirectHandler: redirectHandler)
        }

    func makeUIViewController(context: Context) -> AuthenticatedWebViewController {
        return AuthenticatedWebViewController(viewModel: viewModel, session: session)
    }

    func updateUIViewController(_ uiViewController: AuthenticatedWebViewController, context: Context) {
        // no-op
    }
}

#if DEBUG
struct AuthenticatedWebView_Previews: PreviewProvider {
    static var previews: some View {
        AuthenticatedWebView(isPresented: .constant(true),
                             url: URL(string: "https://www.woocommerce.com")!)
    }
}
#endif

/// A web view that can be authenticated automatically if possible ╮(─▽─)╭
struct AuthenticatableWebView: View {
    let url: URL
    var title: String = ""
    var onDismiss: (() -> Void)? = nil

    @Environment(\.dismiss) var dismiss

    var body: some View {
        Group {
            let stores = ServiceLocator.stores
            let site = stores.sessionManager.defaultSite
            if let site, stores.shouldAuthenticateAdminPage(for: site) {
                NavigationStack {
                    AuthenticatedWebView(isPresented: .constant(true), url: url)
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(Localization.doneButton, action: { dismiss() })
                            }
                        }
                }
            } else {
                // A NavigationStack around SFSafariViewController blocks the sheet's pull-to-dismiss.
                SafariSheetView(url: url)
                    .ignoresSafeArea()
            }
        }
        .onDisappear {
            onDismiss?()
        }
    }
}

private extension AuthenticatableWebView {
    enum Localization {
        static let doneButton = NSLocalizedString(
            "authenticatableWebView.done",
            value: "Done",
            comment: "Button to dismiss a web view"
        )
    }
}
