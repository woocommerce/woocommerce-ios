import Foundation

/// Checks whether an application password approval page belongs to the store being logged into.
public enum ApplicationPasswordSiteMatcher {
    private static let wwwPrefix = "www."
    private static let approvalPage = "authorize-application.php"

    /// True when `candidateURL` is on `siteURL`'s host, ignoring `www.`, case, scheme and port, and at or below its path,
    /// so a subfolder install still matches while a sibling site on the same host doesn't.
    public static func isWithinSite(siteURL: String?, candidateURL: String?) -> Bool {
        guard let site = siteURL.flatMap(siteComponents), let candidate = candidateURL.flatMap(siteComponents) else {
            return false
        }
        let sitePath = serverPath(of: site).map { $0.lowercased() }
        let candidatePath = serverPath(of: candidate).map { $0.lowercased() }
        return comparableHost(of: site) == comparableHost(of: candidate) && candidatePath.starts(with: sitePath)
    }

    public static func isSameSiteAddress(_ siteURL: String?, _ candidateURL: String?) -> Bool {
        isWithinSite(siteURL: siteURL, candidateURL: candidateURL) && isWithinSite(siteURL: candidateURL, candidateURL: siteURL)
    }

    /// Also true with extra path after the page, and checked before `..` is resolved, because some servers run the page
    /// and pass the rest as extra path. Also true when the URL has a user name, so it then fails `isWithinSite`.
    public static func isApprovalPage(_ url: String?) -> Bool {
        guard let components = url.flatMap(componentsWithDefaultScheme) else {
            return false
        }
        return unresolvedPath(of: components).contains(where: isApprovalPageSegment)
    }

    /// The WordPress address that serves the approval page: the URL before the admin directory and the page,
    /// with no trailing slash. Nil when the URL isn't an approval page.
    public static func approvalSiteURL(for authorizationURL: String?) -> String? {
        guard let url = authorizationURL.flatMap(siteComponents) else {
            return nil
        }
        let segments = serverPath(of: url)
        guard let approvalPageIndex = segments.lastIndex(where: isApprovalPageSegment), approvalPageIndex >= 1 else {
            return nil
        }
        var site = URLComponents()
        site.scheme = url.scheme
        site.host = url.host
        site.port = url.port
        site.path = segments.prefix(approvalPageIndex - 1).map { "/" + $0 }.joined()
        return site.string
    }
}

private extension ApplicationPasswordSiteMatcher {
    static func siteComponents(_ url: String) -> URLComponents? {
        guard let components = componentsWithDefaultScheme(url),
              (components.user ?? "").isEmpty,
              (components.password ?? "").isEmpty else {
            return nil
        }
        return components
    }

    static func componentsWithDefaultScheme(_ url: String) -> URLComponents? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: withScheme),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        return components
    }

    static func comparableHost(of components: URLComponents) -> String {
        let host = (components.host ?? "").lowercased()
        return host.hasPrefix(wwwPrefix) ? String(host.dropFirst(wwwPrefix.count)) : host
    }

    static func isApprovalPageSegment(_ segment: String) -> Bool {
        segment.caseInsensitiveCompare(approvalPage) == .orderedSame
    }

    /// The path as a web server resolves it. Servers such as nginx treat an encoded slash (`%2F`) as a separator,
    /// so the path is split on it before decoding. A backslash is split on after decoding, because in a path that
    /// isn't UTF-8 it can be part of a character.
    static func serverPath(of components: URLComponents) -> [String] {
        components.percentEncodedPath
            .replacingOccurrences(of: "%2F", with: "/", options: .caseInsensitive)
            .split(separator: "/")
            .flatMap { decoded($0).split(separator: "\\").map(String.init) }
            .reduce(into: [String]()) { resolved, segment in
                switch segment {
                case ".":
                    break
                case "..":
                    _ = resolved.popLast()
                default:
                    resolved.append(segment)
                }
            }
    }

    /// The path split on every separator a web server may use, with `.` and `..` left in.
    static func unresolvedPath(of components: URLComponents) -> [String] {
        components.percentEncodedPath
            .replacingOccurrences(of: "%2F|%5C", with: "/", options: [.regularExpression, .caseInsensitive])
            .split(separator: "/")
            .map(decoded)
    }

    /// A segment that isn't valid UTF-8 stays percent-encoded.
    static func decoded(_ segment: Substring) -> String {
        segment.removingPercentEncoding ?? String(segment)
    }
}
