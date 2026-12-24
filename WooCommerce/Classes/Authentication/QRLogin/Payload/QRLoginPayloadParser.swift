import Foundation

/// Parses a scanner / deep-link input string into a `QRLoginPayload`.
///
/// The matching is order-sensitive — the first matching variant
/// wins. This type has no dependencies and is fully unit-testable.
struct QRLoginPayloadParser {

    /// Parses `input` (the raw scanner output or inbound URL string) into a
    /// `QRLoginPayload`. Returns `.invalid` for any string that doesn't match
    /// one of the recognised shapes.
    func parse(_ input: String) -> QRLoginPayload {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            return .invalid
        }
        return parse(url)
    }

    /// Parses a pre-built `URL` into a payload. Useful when the caller already
    /// has a `URL` (e.g. an inbound deep-link `URL` from the OS).
    func parse(_ url: URL) -> QRLoginPayload {
        // magic-link is matched on full URL first so a wrong host/path
        // can fall through to the other branches cleanly.
        if let payload = matchMagicLink(url) { return payload }

        // install QR (woocommerce.com/mobile/*).
        if matchesInstallQR(url) { return .installQR }

        // legacy `woocommerce://app-login`.
        if isCustomScheme(url, host: Constants.appLoginHost) {
            return parseAppLogin(url)
        }

        // `woocommerce://qr-login` family.
        if isCustomScheme(url, host: Constants.qrLoginHost) {
            return parseQRLogin(url)
        }

        return .invalid
    }
}

// MARK: - WP.com magic-link

private extension QRLoginPayloadParser {
    func matchMagicLink(_ url: URL) -> QRLoginPayload? {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == Constants.magicLinkHost,
              url.path == Constants.magicLinkPath else {
            return nil
        }
        let params = queryItems(url)
        guard params["action"] == "magic-login",
              params["scheme"] == "woocommerce",
              let token = params["token"], token.isEmpty == false else {
            return nil
        }
        return .magicLink(url: url)
    }
}

// MARK: - Install QR

private extension QRLoginPayloadParser {
    func matchesInstallQR(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == Constants.installQRHost else {
            return false
        }
        // First non-empty path segment must be "mobile".
        let segments = url.pathComponents.filter { $0 != "/" && $0.isEmpty == false }
        return segments.first?.lowercased() == "mobile"
    }
}

// MARK: - `woocommerce://app-login`

private extension QRLoginPayloadParser {
    func parseAppLogin(_ url: URL) -> QRLoginPayload {
        let params = queryItems(url)
        // Legacy app-login also accepts http: it hands off to the existing login screens.
        guard let siteURL = normalisedSiteURL(params["siteUrl"] ?? "", allowedSchemes: ["http", "https"]) else {
            return .invalid
        }
        let siteAddress = siteURL.absoluteString
        // `wpcomEmail` takes precedence over `username`.
        if let email = params["wpcomEmail"], email.isEmpty == false {
            return .appLoginWPCom(siteURL: siteAddress, email: email)
        }
        if let username = params["username"], username.isEmpty == false {
            return .appLoginUsername(siteURL: siteAddress, username: username)
        }
        return .invalid
    }
}

// MARK: - `woocommerce://qr-login`

private extension QRLoginPayloadParser {
    func parseQRLogin(_ url: URL) -> QRLoginPayload {
        let params = queryItems(url)
        let siteURLRaw = params["siteUrl"]
        let hasSiteURL = (siteURLRaw?.isEmpty == false)

        let token = params["token"]
        let encrypted = params["encrypted"]

        // Self-hosted branch is gated on `siteUrl` being present,
        // so a wp.com payload that happens to carry `siteUrl` is never silently
        // rerouted to wp.com.
        if hasSiteURL {
            guard let siteURL = normalisedSelfHostedSiteURL(siteURLRaw ?? "") else {
                return .invalid
            }
            if let token, token.isEmpty == false {
                guard isValidSelfHostedToken(token) else {
                    return .invalid
                }
                return .selfHosted(token: token, siteURL: siteURL)
            }
            return .siteURLOnly(siteURL: siteURL)
        }

        // No siteUrl: only the wp.com branch can apply.
        guard let token, isValidWPComToken(token),
              let encrypted, encrypted.isEmpty == false else {
            return .invalid
        }
        return .wpCom(token: token, encrypted: encrypted)
    }

    /// Release builds are https-only: the `/scan` token and the `/exchange`
    /// Application Password must never travel in cleartext. DEBUG builds also
    /// accept `http` so the flow can be exercised against a local test server.
    func normalisedSelfHostedSiteURL(_ raw: String) -> URL? {
        normalisedSiteURL(raw, allowedSchemes: Self.allowedSelfHostedSchemes)
    }

    /// Schemes accepted for a self-hosted `siteUrl`. `http` is DEBUG-only — see
    /// `normalisedSelfHostedSiteURL`.
    #if DEBUG
    static let allowedSelfHostedSchemes: Set<String> = ["https", "http"]
    #else
    static let allowedSelfHostedSchemes: Set<String> = ["https"]
    #endif

    func isValidSelfHostedToken(_ token: String) -> Bool {
        token.range(of: #"^[A-Za-z0-9]{64,512}$"#, options: .regularExpression) != nil
    }

    func isValidWPComToken(_ token: String) -> Bool {
        token.range(of: #"^[A-Fa-f0-9]{64}:[A-Fa-f0-9]{32}$"#, options: .regularExpression) != nil
    }
}

// MARK: - Helpers

private extension QRLoginPayloadParser {
    /// Returns `true` when `url` is one of our case-insensitive
    /// `woocommerce://<host>` deep links and its path is empty or `/`.
    func isCustomScheme(_ url: URL, host expectedHost: String) -> Bool {
        guard url.scheme?.lowercased() == Constants.customScheme,
              url.host?.lowercased() == expectedHost else {
            return false
        }
        return url.path.isEmpty || url.path == "/"
    }

    /// The one check for every store address a link or QR code carries. Returns the address
    /// rebuilt from its parsed parts, so later screens and requests never see the raw text.
    ///
    /// Only a scheme, host, port and path are accepted. Userinfo, a query, a fragment and an
    /// empty path segment (`//`) have no place in a store address and are refused (WOOMOB-5201).
    func normalisedSiteURL(_ raw: String, allowedSchemes: Set<String>) -> URL? {
        guard let components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              allowedSchemes.contains(scheme),
              let host = components.host, host.isEmpty == false,
              components.user == nil, components.password == nil,
              (components.query ?? "").isEmpty,
              (components.fragment ?? "").isEmpty,
              components.percentEncodedPath.contains("//") == false else {
            return nil
        }
        var normalised = components
        normalised.scheme = scheme
        normalised.host = host.lowercased()
        normalised.query = nil
        normalised.fragment = nil
        if normalised.percentEncodedPath.hasSuffix("/") {
            normalised.percentEncodedPath.removeLast()
        }
        return normalised.url
    }

    func queryItems(_ url: URL) -> [String: String] {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else {
            return [:]
        }
        var result: [String: String] = [:]
        for item in items where item.value != nil {
            result[item.name] = item.value
        }
        return result
    }

    enum Constants {
        static let customScheme = "woocommerce"
        static let qrLoginHost = "qr-login"
        static let appLoginHost = "app-login"
        static let magicLinkHost = "wordpress.com"
        static let magicLinkPath = "/wp-login.php"
        static let installQRHost = "woocommerce.com"
    }
}
