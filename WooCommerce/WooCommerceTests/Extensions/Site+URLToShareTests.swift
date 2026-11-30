import Foundation
import Testing
import Yosemite
@testable import WooCommerce

struct SiteURLToShareTests {
    private let storeURL = "https://example.com"

    @Test(arguments: [(false, SiteVisibility.privateSite), (true, .publicSite)])
    func test_urlToShare_when_store_is_public_then_returns_store_url(isWordPressComStore: Bool, visibility: SiteVisibility) {
        // Given
        let site = Site.fake().copy(url: storeURL, isWordPressComStore: isWordPressComStore, visibility: visibility)

        // When
        let url = site.urlToShare

        // Then
        #expect(url?.absoluteString == storeURL)
    }

    // Visitors can't open a private or coming soon store, so sharing its address would mislead them.
    @Test(arguments: [SiteVisibility.privateSite, .comingSoon])
    func test_urlToShare_when_WordPressCom_store_is_not_public_then_returns_nil(visibility: SiteVisibility) {
        // Given
        let site = Site.fake().copy(url: storeURL, isWordPressComStore: true, visibility: visibility)

        // When
        let url = site.urlToShare

        // Then
        #expect(url == nil)
    }
}
