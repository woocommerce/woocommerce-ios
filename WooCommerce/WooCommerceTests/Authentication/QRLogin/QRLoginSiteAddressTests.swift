import Foundation
import Testing
@testable import WooCommerce

struct QRLoginSiteAddressTests {
    @Test(arguments: [
        ("https://store.example", "store.example"),
        ("https://store.example:443/", "store.example"),
        ("https://store.example:8443/shop/", "store.example:8443/shop"),
        ("https://my-st\u{14D}re.example", "xn--my-stre-9lb.example"),
        ("https://store.example/\u{202E}shop", "store.example/%E2%80%AEshop")
    ])
    func qrLoginSiteAddress_shows_punycode_host_custom_port_and_path(url: String, expected: String) throws {
        #expect(try #require(URL(string: url)).qrLoginSiteAddress == expected)
    }
}
