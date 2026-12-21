import Foundation
import Testing
import Yosemite
@testable import WooCommerce

private let storeURL = "https://example.com"

struct SiteURLToShareTests {
    // Visitors can't open a private or coming soon WordPress.com store, so it has no address to share.
    @Test(arguments: [
        (false, SiteVisibility.privateSite, URL(string: storeURL)), // Self-hosted stores always share.
        (true, .publicSite, URL(string: storeURL)),
        (true, .privateSite, nil),
        (true, .comingSoon, nil)
    ])
    func test_urlToShare_then_returns_store_url_only_for_stores_visitors_can_open(isWordPressComStore: Bool,
                                                                                  visibility: SiteVisibility,
                                                                                  expectedURL: URL?) {
        // Given
        let site = Site.fake().copy(url: storeURL, isWordPressComStore: isWordPressComStore, visibility: visibility)

        // When
        let url = site.urlToShare

        // Then
        #expect(url == expectedURL)
    }
}
