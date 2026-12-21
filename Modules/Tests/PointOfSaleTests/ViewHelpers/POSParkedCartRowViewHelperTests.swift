import Foundation
import Testing
@testable import PointOfSale
import struct Yosemite.POSParkedCart
import struct Yosemite.POSParkedCartSnapshot
import WooFoundation

struct POSParkedCartRowViewHelperTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let sut = POSParkedCartRowViewHelper(locale: Locale(identifier: "en_US"),
                                                 calendar: Calendar(identifier: .gregorian))
    private let currencyFormatter = CurrencyFormatter(currencySettings: CurrencySettings())

    @Test func test_title_when_name_set_then_returns_name() {
        // Given
        let cart = makeCart(name: "Sam, blue jacket", itemNames: ["Apples", "Jam"], itemCount: 2)

        // When
        let title = sut.title(for: cart)

        // Then
        #expect(title == "Sam, blue jacket")
    }

    @Test func test_title_when_no_name_and_four_items_then_returns_first_two_plus_two_more() {
        // Given
        let cart = makeCart(name: nil, itemNames: ["Apples", "Jam", "Bread", "Milk"], itemCount: 4)

        // When
        let title = sut.title(for: cart)

        // Then
        #expect(title == "Apples, Jam +2 more")
    }

    @Test func test_title_when_no_name_and_three_items_then_returns_first_two_plus_one_more() {
        // Given
        let cart = makeCart(name: nil, itemNames: ["Apples", "Jam", "Bread"], itemCount: 3)

        // When
        let title = sut.title(for: cart)

        // Then
        #expect(title == "Apples, Jam +1 more")
    }

    @Test func test_title_when_no_name_and_one_item_then_returns_item_name() {
        // Given
        let cart = makeCart(name: nil, itemNames: ["Apples"], itemCount: 1)

        // When
        let title = sut.title(for: cart)

        // Then
        #expect(title == "Apples")
    }

    @Test func test_title_when_no_name_and_two_items_then_returns_both_names_without_more() {
        // Given
        let cart = makeCart(name: nil, itemNames: ["Apples", "Jam"], itemCount: 2)

        // When
        let title = sut.title(for: cart)

        // Then
        #expect(title == "Apples, Jam")
    }

    @Test func test_title_when_no_name_and_no_items_then_returns_fallback() {
        // Given
        let cart = makeCart(name: nil, itemNames: [], itemCount: 0)

        // When
        let title = sut.title(for: cart)

        // Then
        #expect(title == "Saved cart")
    }

    @Test func test_title_when_name_is_blank_then_uses_items() {
        // Given
        let cart = makeCart(name: "  ", itemNames: ["Apples"], itemCount: 1)

        // When
        let title = sut.title(for: cart)

        // Then
        #expect(title == "Apples")
    }

    @Test func test_subtitle_when_parked_25_minutes_ago_then_contains_item_count_and_age() {
        // Given
        let cart = makeCart(name: nil, itemNames: ["Apples", "Jam"], itemCount: 4, parkedAt: now.addingTimeInterval(-25 * 60))

        // When
        let subtitle = sut.subtitle(for: cart, now: now, currencyFormatter: currencyFormatter)

        // Then
        #expect(subtitle.contains("4 items"))
        #expect(subtitle.contains("25"))
    }

    @Test func test_subtitle_when_one_item_then_uses_singular() {
        // Given
        let cart = makeCart(name: nil, itemNames: ["Apples"], itemCount: 1, parkedAt: now.addingTimeInterval(-60 * 60))

        // When
        let subtitle = sut.subtitle(for: cart, now: now, currencyFormatter: currencyFormatter)

        // Then
        #expect(subtitle.contains("1 item"))
        #expect(!subtitle.contains("1 items"))
    }

    @Test func test_subtitle_when_name_set_then_appends_item_names() {
        // Given
        let cart = makeCart(name: "Sam", itemNames: ["Apples", "Jam"], itemCount: 2, parkedAt: now.addingTimeInterval(-60 * 60))

        // When
        let subtitle = sut.subtitle(for: cart, now: now, currencyFormatter: currencyFormatter)

        // Then
        #expect(subtitle.contains("2 items"))
        #expect(subtitle.contains("Apples, Jam"))
    }

    @Test func test_subtitle_when_no_name_then_does_not_repeat_item_names() {
        // Given
        let cart = makeCart(name: nil, itemNames: ["Apples", "Jam"], itemCount: 2, parkedAt: now.addingTimeInterval(-60 * 60))

        // When
        let subtitle = sut.subtitle(for: cart, now: now, currencyFormatter: currencyFormatter)

        // Then
        #expect(!subtitle.contains("Apples"))
    }

    @Test func test_subtitle_when_no_name_then_starts_with_total_then_count_and_age() {
        // Given
        let cart = makeCart(name: nil, itemNames: ["Apples"], itemCount: 4, parkedAt: now.addingTimeInterval(-25 * 60), total: "25.5")

        // When
        let subtitle = sut.subtitle(for: cart, now: now, currencyFormatter: currencyFormatter)

        // Then
        #expect(subtitle == "$25.50 · 4 items · 25 min. ago")
    }

    @Test func test_subtitle_when_name_set_then_starts_with_total_and_ends_with_item_names() {
        // Given
        let cart = makeCart(name: "Sam", itemNames: ["Apples", "Jam"], itemCount: 2, parkedAt: now.addingTimeInterval(-25 * 60), total: "25.5")

        // When
        let subtitle = sut.subtitle(for: cart, now: now, currencyFormatter: currencyFormatter)

        // Then
        #expect(subtitle == "$25.50 · 2 items · 25 min. ago · Apples, Jam")
    }

    @Test func test_formattedTotal_when_amount_and_currency_then_returns_formatted_amount() {
        // Given
        let cart = makeCart(name: nil, itemNames: [], itemCount: 0, total: "25.5")
        let formatter = CurrencyFormatter(currencySettings: CurrencySettings())

        // When
        let total = sut.formattedTotal(for: cart, currencyFormatter: formatter)

        // Then
        #expect(total.contains("25.50"))
    }

    private func makeCart(name: String?,
                          itemNames: [String],
                          itemCount: Int,
                          parkedAt: Date? = nil,
                          total: String = "10.00") -> POSParkedCart {
        POSParkedCart(id: 1,
                      name: name,
                      parkedAt: parkedAt ?? now,
                      total: total,
                      currency: "USD",
                      itemNames: itemNames,
                      itemCount: itemCount,
                      snapshot: .success(POSParkedCartSnapshot(rows: [])))
    }
}
