import Testing
@testable import WordPressAuthenticator

/// Tests for `WordPressAuthenticator.displaySiteAddress(for:)`, the address login screens show.
///
/// Regression coverage for WOOMOB-5201.
struct DisplaySiteAddressTests {

    @Test(arguments: [
        ("store.example", "store.example"),
        ("https://Store.Example/", "store.example"),
        ("https://store.example/shop/", "store.example/shop"),
        ("http://store.example", "store.example"),
        ("http://store.example:80", "store.example"),
        ("https://store.example:443/shop", "store.example/shop"),
        ("http://store.example:8080/shop", "store.example:8080/shop"),
        ("https://[::1]:8080/shop", "[::1]:8080/shop"),
        ("https://xn--fsq.xn--fsq", "xn--fsq.xn--fsq"),
        ("store.example/wp-admin/", "store.example")
    ])
    func test_displaySiteAddress_when_address_is_a_store_address_then_shows_host_port_and_path(address: String, expected: String) {
        // When
        let shown = WordPressAuthenticator.displaySiteAddress(for: address)

        // Then
        #expect(shown == expected)
    }

    @Test(arguments: [
        ("https://attacker.example/://mystore.com", "attacker.example/://mystore.com"),
        ("https://attacker.example/#://mystore.com", "attacker.example"),
        ("https://attacker.example#://mystore.com", "attacker.example"),
        ("https://attacker.example/?://mystore.com", "attacker.example"),
        ("https://mystore.com@attacker.example", "attacker.example"),
        ("https://mystore.com:secret@attacker.example/shop", "attacker.example/shop"),
        ("https://attacker.example//mystore.com/shop", "attacker.example//mystore.com/shop")
    ])
    func test_displaySiteAddress_when_address_names_another_store_after_the_host_then_real_host_comes_first(address: String, expected: String) {
        // When
        let shown = WordPressAuthenticator.displaySiteAddress(for: address)

        // Then
        #expect(shown == expected)
    }

    @Test(arguments: [
        "https://attacker.example\\://mystore.com",
        "https://attacker.example:443://mystore.com",
        "mystore.com://attacker.example",
        ""
    ])
    func test_displaySiteAddress_when_address_has_no_web_host_then_whole_text_is_shown(address: String) {
        // When
        let shown = WordPressAuthenticator.displaySiteAddress(for: address)

        // Then
        #expect(shown == address)
    }
}
