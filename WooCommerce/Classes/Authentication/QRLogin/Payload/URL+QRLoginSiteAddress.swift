import Foundation

extension URL {
    /// The store address as every QR-login screen shows it: host, non-default port and path.
    /// The host is in punycode form, so internationalized names always read the same way.
    var qrLoginSiteAddress: String {
        guard let components = URLComponents(url: self, resolvingAgainstBaseURL: false),
              let host = components.encodedHost, host.isNotEmpty else {
            return absoluteString
        }
        let defaultPort = components.scheme?.lowercased() == "http" ? 80 : 443
        let port = components.port.flatMap { $0 == defaultPort ? nil : ":\($0)" } ?? ""
        var path = components.percentEncodedPath
        while path.hasSuffix("/") {
            path.removeLast()
        }
        return host + port + path
    }
}
