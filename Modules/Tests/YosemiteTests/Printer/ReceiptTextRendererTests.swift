import Testing
import Foundation
@testable import Yosemite
import Hardware

struct ReceiptTextRendererTests {
    private let builder: ReceiptTextRenderer

    init() {
        builder = ReceiptTextRenderer(dateFormatter: Self.makeFixedDateFormatter())
    }

    @Test func test_makeReceiptText_when_card_details_present_then_renders_store_items_totals_and_card_block() {
        // Given
        let content = makeContent(orderNote: "Thanks for shopping!")
        let storeInformation = makeStoreInformation()
        let cardDetails = makeCardDetails(receipt: makeReceiptDetails())

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: storeInformation, cardDetails: cardDetails)

        // Then
        // Store header + contact
        #expect(receipt.contains("My Store"))
        #expect(receipt.contains("123 Main St"))
        #expect(receipt.contains("555-1234"))
        #expect(receipt.contains("shop@example.com"))
        // Date + order number
        #expect(receipt.contains("Date Paid"))
        #expect(receipt.contains("2023-11-14"))
        #expect(receipt.contains("Order #42"))
        // Line item + total
        #expect(receipt.contains("T-Shirt"))
        #expect(receipt.contains("$25.00"))
        #expect(receipt.contains("Total"))
        #expect(receipt.contains("$27.50"))
        // Order note
        #expect(receipt.contains("Notes"))
        #expect(receipt.contains("Thanks for shopping!"))
        // Card + EMV block
        #expect(receipt.contains("Payment Method"))
        #expect(receipt.contains("Visa - 4242"))
        #expect(receipt.contains("Application Name: Visa Credit"))
        #expect(receipt.contains("AID: A0000000031010"))
        #expect(receipt.contains("Account Type: Credit"))
        // Footer
        #expect(receipt.contains("Returns accepted within 30 days"))
    }

    @Test func test_makeReceiptText_when_card_details_absent_then_renders_without_card_fields() {
        // Given
        let content = makeContent(orderNote: nil)
        let storeInformation = makeStoreInformation()

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: storeInformation, cardDetails: nil)

        // Then
        // Common content still renders (order number is payment-method independent).
        #expect(receipt.contains("My Store"))
        #expect(receipt.contains("T-Shirt"))
        #expect(receipt.contains("Total"))
        #expect(receipt.contains("Order #42"))
        // No card / EMV block, and no dangling separators or empty values.
        #expect(receipt.contains("Payment Method") == false)
        #expect(receipt.contains("Application Name") == false)
        #expect(receipt.contains("AID:") == false)
        #expect(receipt.contains("Account Type") == false)
        #expect(receipt.contains("Visa") == false)
        #expect(receipt.contains(" - ") == false)
    }

    @Test func test_makeReceiptText_when_card_details_present_then_prints_card_instead_of_payment_method_title() {
        // Given
        let content = makeContent(paymentMethodTitle: "WooPayments")
        let cardDetails = makeCardDetails(receipt: nil)

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: makeStoreInformation(), cardDetails: cardDetails)

        // Then
        #expect(receipt.contains("Payment Method\nVisa - 4242\n"))
        #expect(receipt.contains("WooPayments") == false)
    }

    @Test(arguments: ["Pay in Person", "Scan to Pay", "Order marked as paid"])
    func test_makeReceiptText_when_card_details_absent_then_prints_payment_method_title(title: String) {
        // Given
        let content = makeContent(paymentMethodTitle: title)

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: makeStoreInformation(), cardDetails: nil)

        // Then
        #expect(receipt.contains("Order #42\nPayment Method\n\(title)\n"))
    }

    @Test func test_makeReceiptText_when_payment_method_title_is_long_then_wraps_within_lineWidth() {
        // Given
        let title = String(repeating: "Payment ", count: 10)
        let content = makeContent(paymentMethodTitle: title)

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: makeStoreInformation(), cardDetails: nil)

        // Then
        #expect(receipt.contains("Payment Method"))
        #expect(receipt.split(separator: "\n").allSatisfy { $0.count <= ReceiptTextRenderer.Constants.defaultLineWidth })
    }

    @Test(arguments: [nil, "", "   "] as [String?])
    func test_makeReceiptText_when_card_details_absent_and_payment_method_title_empty_then_omits_payment_method_block(title: String?) {
        // Given
        let content = makeContent(paymentMethodTitle: title)

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: makeStoreInformation(), cardDetails: nil)

        // Then
        #expect(receipt.contains("Payment Method") == false)
        #expect(receipt.contains("Order #42\n---"))
        #expect(receipt.contains("\n\n") == false)
    }

    @Test func test_makeReceiptText_when_card_present_without_emv_then_renders_payment_method_only() {
        // Given
        let content = makeContent(orderNote: nil)
        let storeInformation = makeStoreInformation()
        let cardDetails = makeCardDetails(receipt: nil)

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: storeInformation, cardDetails: cardDetails)

        // Then
        #expect(receipt.contains("Payment Method"))
        #expect(receipt.contains("Visa - 4242"))
        #expect(receipt.contains("Application Name") == false)
        #expect(receipt.contains("AID:") == false)
        #expect(receipt.contains("Account Type") == false)
    }

    @Test func test_makeReceiptText_when_content_is_long_then_every_line_stays_within_lineWidth() {
        // Given
        let content = makeContent(
            orderNote: "Please leave the package at the back door near the blue recycling bins, thanks so much for the help",
            lineItems: [
                ReceiptLineItem(title: "Hand-Thrown Stoneware Dinner Plate Set of Six",
                                quantity: "2",
                                amount: "$249.00",
                                attributes: [ReceiptLineAttribute(name: "Color", value: "Midnight Blue"),
                                             ReceiptLineAttribute(name: "Finish", value: "Matte Glaze")])
            ])
        let storeInformation = makeStoreInformation()
        let cardDetails = makeCardDetails(receipt: makeReceiptDetails())

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: storeInformation, cardDetails: cardDetails)

        // Then
        for line in receipt.split(separator: "\n", omittingEmptySubsequences: false) {
            #expect(line.count <= ReceiptTextRenderer.Constants.defaultLineWidth)
        }
    }

    @Test func test_makeReceiptText_when_item_too_wide_then_wraps_title_and_keeps_amount_column() {
        // Given
        let content = makeContent(lineItems: [
            ReceiptLineItem(title: "Extra Large Premium Organic Cotton Hooded Sweatshirt",
                            quantity: "1",
                            amount: "$89.00",
                            attributes: [])
        ])

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: makeStoreInformation(), cardDetails: nil)

        // Then
        let lines = receipt.split(separator: "\n").map(String.init)
        #expect(receipt.contains("Extra Large Premium Organic Cotton"))
        #expect(lines.contains { $0.hasSuffix("$89.00") && $0.count <= ReceiptTextRenderer.Constants.defaultLineWidth })
    }

    @Test func test_makeReceiptText_renders_line_item_attributes_after_title() {
        // Given
        let content = makeContent(lineItems: [
            ReceiptLineItem(title: "T-Shirt",
                            quantity: "2",
                            amount: "$50.00",
                            attributes: [ReceiptLineAttribute(name: "Color", value: "Blue"),
                                         ReceiptLineAttribute(name: "Size", value: "M")])
        ])

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: makeStoreInformation(), cardDetails: nil)

        // Then
        #expect(receipt.contains("T-Shirt. Color Blue, Size M x2"))
    }

    @Test(arguments: zip(
        [CardBrand.visa, .amex, .masterCard, .discover, .jcb, .dinersClub,
         .interac, .unionPay, .eftposAu, .cartesBancaires, .girocard],
        ["Visa", "American Express", "Mastercard", "Discover", "JCB", "Diners Club",
         "Interac", "UnionPay", "eftpos", "Cartes Bancaires", "girocard"]))
    func test_makeReceiptText_renders_canonical_card_brand_name(brand: CardBrand, expectedName: String) {
        // Given
        let cardDetails = makeCardDetails(brand: brand, receipt: nil)

        // When
        let receipt = builder.makeReceiptText(content: makeContent(), storeInformation: makeStoreInformation(), cardDetails: cardDetails)

        // Then
        #expect(receipt.contains("\(expectedName) - 4242"))
    }

    @Test func test_makeReceiptText_when_brand_is_unknown_then_shows_last4_without_separator() {
        // Given
        let cardDetails = makeCardDetails(brand: .unknown, receipt: nil)

        // When
        let receipt = builder.makeReceiptText(content: makeContent(), storeInformation: makeStoreInformation(), cardDetails: cardDetails)

        // Then
        #expect(receipt.contains("Payment Method"))
        #expect(receipt.contains("4242"))
        #expect(receipt.contains(" - 4242") == false)
    }

    @Test func test_makeReceiptText_when_no_line_items_or_totals_then_still_renders_header() {
        // Given
        let content = makeContent(lineItems: [], cartTotals: [])

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: makeStoreInformation(), cardDetails: nil)

        // Then
        #expect(receipt.contains("My Store"))
        #expect(receipt.isEmpty == false)
    }

    @Test func test_makeReceiptText_when_sections_are_empty_then_no_consecutive_separators() {
        // Given
        let content = makeContent(orderNote: nil, lineItems: [], cartTotals: [])

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: makeStoreInformation(), cardDetails: nil)

        // Then
        let separator = String(repeating: "-", count: ReceiptTextRenderer.Constants.defaultLineWidth)
        #expect(receipt.contains(separator + "\n" + separator) == false)
    }

    @Test func test_makeReceiptText_when_emv_fields_are_long_then_every_line_stays_within_lineWidth() {
        // Given
        let longReceipt = ReceiptDetails(
            applicationPreferredName: "Some Extremely Long Card Scheme Application Preferred Name For Testing",
            dedicatedFileName: String(repeating: "A0000000031010", count: 4),
            authorizationResponseCode: "00",
            applicationCryptogram: "0102030405060708",
            terminalVerificationResults: "0000000000",
            transactionStatusInformation: "E800",
            accountType: "A Very Long Account Type Description That Should Wrap Across Several Lines")
        let cardDetails = makeCardDetails(receipt: longReceipt)

        // When
        let receipt = builder.makeReceiptText(content: makeContent(), storeInformation: makeStoreInformation(), cardDetails: cardDetails)

        // Then
        for line in receipt.split(separator: "\n", omittingEmptySubsequences: false) {
            #expect(line.count <= ReceiptTextRenderer.Constants.defaultLineWidth)
        }
    }

    @Test func test_makeReceiptText_when_amount_exceeds_lineWidth_then_every_line_stays_within_lineWidth() {
        // Given
        let hugeAmount = String(repeating: "9", count: 60)
        let content = makeContent(lineItems: [ReceiptLineItem(title: "Item", quantity: "1", amount: hugeAmount, attributes: [])],
                                  cartTotals: [ReceiptTotalLine(description: "Total", amount: hugeAmount)])

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: makeStoreInformation(), cardDetails: nil)

        // Then
        for line in receipt.split(separator: "\n", omittingEmptySubsequences: false) {
            #expect(line.count <= ReceiptTextRenderer.Constants.defaultLineWidth)
        }
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func test_makeReceiptText_when_store_address_is_multiline_then_each_line_is_centered_independently(lineBreak: String) {
        // Given
        let renderer = ReceiptTextRenderer(lineWidth: 20, dateFormatter: Self.makeFixedDateFormatter())
        let storeInformation = ReceiptStoreInformation(storeName: nil,
                                                       storeAddress: "AB" + lineBreak + "CDEFGH",
                                                       phone: nil,
                                                       email: nil,
                                                       refundReturnsPolicy: nil)
        let content = makeContent(lineItems: [], cartTotals: [])

        // When
        let receipt = renderer.makeReceiptText(content: content, storeInformation: storeInformation, cardDetails: nil)

        // Then — each address line is centered on its own, not laid out across the embedded newline
        // (the second line previously printed flush-left).
        let lines = receipt.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.contains(String(repeating: " ", count: 9) + "AB"))
        #expect(lines.contains(String(repeating: " ", count: 7) + "CDEFGH"))
    }

    @Test func test_makeReceiptText_when_store_address_uses_CRLF_at_default_lineWidth_then_header_lines_are_balanced() {
        // Given — store details shaped like the WOOMOB-3454 report, with the CRLF address a wp-admin textarea saves.
        let storeInformation = ReceiptStoreInformation(
            storeName: "Everyday Pay",
            storeAddress: "12345 Example Street S\r\nSpringfield Heights, CA 90000",
            phone: "05555 465 5556",
            email: "shop@everyday-pay.example",
            refundReturnsPolicy: "365 days to return in saleable condition, just bring it back with the receipt and we'll sort you out.")
        let content = makeContent(lineItems: [], cartTotals: [])

        // When
        let receipt = builder.makeReceiptText(content: content, storeInformation: storeInformation, cardDetails: nil)

        // Then — previously the CRLF stayed inside one wrapped line, leaving the postcode alone on its own line.
        let separator = String(repeating: "-", count: ReceiptTextRenderer.Constants.defaultLineWidth)
        let header = receipt.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .prefix { $0 != separator }
        #expect(Array(header) == [
            String(repeating: " ", count: 18) + "Everyday Pay",
            String(repeating: " ", count: 13) + "12345 Example Street S",
            String(repeating: " ", count: 9) + "Springfield Heights, CA 90000",
            String(repeating: " ", count: 17) + "05555 465 5556",
            String(repeating: " ", count: 11) + "shop@everyday-pay.example"
        ])
    }

    @Test func test_makeDateFormatter_when_store_timezone_differs_from_device_then_formats_in_store_timezone() throws {
        // Given
        // 2023-11-14 22:13:20 UTC: already Nov 15 in Bangkok, still Nov 14 in Honolulu.
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let locale = Locale(identifier: "en_US")
        let bangkok = try #require(TimeZone(identifier: "Asia/Bangkok"))
        let honolulu = try #require(TimeZone(identifier: "Pacific/Honolulu"))

        // When
        let bangkokText = ReceiptTextRenderer.makeDateFormatter(timeZone: bangkok, locale: locale).string(from: date)
        let honoluluText = ReceiptTextRenderer.makeDateFormatter(timeZone: honolulu, locale: locale).string(from: date)

        // Then
        #expect(bangkokText.contains("Nov 15, 2023"))
        #expect(bangkokText.contains("5:13"))
        #expect(honoluluText.contains("Nov 14, 2023"))
        #expect(honoluluText.contains("12:13"))
    }

    @Test(arguments: ["en_TH", "th_TH", "ja_JP@calendar=japanese"])
    func test_makeDateFormatter_when_device_locale_uses_non_gregorian_calendar_then_prints_gregorian_year(localeIdentifier: String) throws {
        // Given
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let storeTimeZone = try #require(TimeZone(identifier: "Asia/Bangkok"))
        let formatter = ReceiptTextRenderer.makeDateFormatter(timeZone: storeTimeZone, locale: Locale(identifier: localeIdentifier))

        // When
        let text = formatter.string(from: date)

        // Then
        // 2023 is 2566 in the Buddhist era and Reiwa 5 in the Japanese calendar.
        #expect(text.contains("2023"))
        #expect(text.contains("2566") == false)
        #expect(text.contains("BE") == false)
    }

    @Test func test_makeReceiptText_when_using_store_date_formatter_then_prints_paid_date_in_store_timezone() throws {
        // Given
        let storeTimeZone = try #require(TimeZone(identifier: "Asia/Bangkok"))
        let renderer = ReceiptTextRenderer(dateFormatter: ReceiptTextRenderer.makeDateFormatter(timeZone: storeTimeZone,
                                                                                                 locale: Locale(identifier: "en_TH")))

        // When
        let receipt = renderer.makeReceiptText(content: makeContent(), storeInformation: makeStoreInformation(), cardDetails: nil)

        // Then
        #expect(receipt.contains("15 Nov 2023"))
        #expect(receipt.contains("2566") == false)
    }
}

private extension ReceiptTextRendererTests {
    static func makeFixedDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    func makeContent(orderNote: String? = nil,
                     paymentMethodTitle: String? = nil,
                     lineItems: [ReceiptLineItem] = [ReceiptLineItem(title: "T-Shirt", quantity: "1", amount: "$25.00", attributes: [])],
                     cartTotals: [ReceiptTotalLine] = [ReceiptTotalLine(description: "Subtotal", amount: "$25.00"),
                                                       ReceiptTotalLine(description: "Total", amount: "$27.50")]) -> ReceiptContent {
        ReceiptContent(
            parameters: CardPresentReceiptParameters(amount: 2750,
                                                     formattedAmount: "$27.50",
                                                     currency: "USD",
                                                     date: Date(timeIntervalSince1970: 1_700_000_000),
                                                     storeName: "My Store",
                                                     cardDetails: makeCardDetails(receipt: nil),
                                                     orderID: 42),
            lineItems: lineItems,
            cartTotals: cartTotals,
            orderNote: orderNote,
            paymentMethodTitle: paymentMethodTitle
        )
    }

    func makeStoreInformation() -> ReceiptStoreInformation {
        ReceiptStoreInformation(storeName: "My Store",
                                storeAddress: "123 Main St",
                                phone: "555-1234",
                                email: "shop@example.com",
                                refundReturnsPolicy: "Returns accepted within 30 days")
    }

    func makeCardDetails(brand: CardBrand = .visa, receipt: ReceiptDetails?) -> CardPresentTransactionDetails {
        CardPresentTransactionDetails(last4: "4242",
                                      expMonth: 12,
                                      expYear: 2030,
                                      cardholderName: "Jane Doe",
                                      brand: brand,
                                      availableNetworks: nil,
                                      generatedCard: nil,
                                      receipt: receipt,
                                      emvAuthData: nil,
                                      wallet: nil,
                                      network: nil)
    }

    func makeReceiptDetails() -> ReceiptDetails {
        ReceiptDetails(applicationPreferredName: "Visa Credit",
                       dedicatedFileName: "A0000000031010",
                       authorizationResponseCode: "00",
                       applicationCryptogram: "0102030405060708",
                       terminalVerificationResults: "0000000000",
                       transactionStatusInformation: "E800",
                       accountType: "Credit")
    }
}
