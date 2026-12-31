import Testing
import Foundation
import Fakes
@testable import Yosemite
@testable import Hardware
import class WooFoundation.CurrencySettings

/// ReceiptPrinterService Unit Tests
@Suite(.timeLimit(.minutes(5)))
struct ReceiptPrinterServiceTests {
    private let printerDiscoveryService: MockPrinterDiscoveryService

    init() {
        printerDiscoveryService = MockPrinterDiscoveryService()
    }

    @Test func test_connectionStatusUpdates_forwards_service_stream() async {
        // Given
        let sut = makeService()
        let device = PrinterDevice(id: "1", name: "Printer 1")
        printerDiscoveryService.emitConnectionStatus(.connected(device))

        // When
        var status: PrinterConnectionStatus?
        for await update in sut.connectionStatusUpdates() {
            status = update
            break
        }

        // Then
        #expect(status == .connected(device))
    }

    @Test func test_printerStatusUpdates_forwards_service_stream() async {
        // Given
        let sut = makeService()
        let status = PrinterStatus(paper: .nearEmpty, isCoverOpen: false, firmwareVersion: "1.2")
        printerDiscoveryService.emitPrinterStatus(status)

        // When
        var received: PrinterStatus?
        for await update in sut.printerStatusUpdates() {
            received = update
            break
        }

        // Then
        #expect(received == status)
    }

    @Test func test_discover_forwards_service_stream_yielding_devices() async throws {
        // Given
        let sut = makeService()
        let devices = [PrinterDevice(id: "1", name: "Printer 1"),
                       PrinterDevice(id: "2", name: "Printer 2")]
        printerDiscoveryService.devicesToDiscover = devices

        // When
        var found: [PrinterDevice] = []
        for try await device in sut.discover() {
            found.append(device)
        }

        // Then
        #expect(found == devices)
        #expect(printerDiscoveryService.discoverWasCalled)
    }

    @Test func test_discover_when_service_stream_throws_then_propagates_error() async throws {
        // Given
        let sut = makeService()
        printerDiscoveryService.discoveryError = SampleError.connectionFailed

        // When / Then
        await #expect(throws: SampleError.connectionFailed) {
            for try await _ in sut.discover() {}
        }
    }

    @Test func test_stopDiscovery_forwards_to_service() async {
        // Given
        let sut = makeService()

        // When
        await sut.stopDiscovery()

        // Then
        #expect(printerDiscoveryService.stopDiscoveryWasCalled)
    }

    @Test func test_connect_forwards_device_to_service() async throws {
        // Given
        let sut = makeService()
        let device = PrinterDevice(id: "1", name: "Printer 1")

        // When
        try await sut.connect(to: device)

        // Then
        #expect(printerDiscoveryService.connectedDevice == device)
    }

    @Test func test_connect_when_service_throws_then_propagates_error() async {
        // Given
        let sut = makeService()
        printerDiscoveryService.connectError = SampleError.connectionFailed
        let device = PrinterDevice(id: "1", name: "Printer 1")

        // When / Then
        await #expect(throws: SampleError.connectionFailed) {
            try await sut.connect(to: device)
        }
    }

    @Test func test_disconnect_forwards_to_service() async {
        // Given
        let sut = makeService()

        // When
        await sut.disconnect()

        // Then
        #expect(printerDiscoveryService.disconnectWasCalled)
    }

    @Test func test_printReceipt_renders_text_and_forwards_to_service() async throws {
        // Given
        let sut = makeService()
        let content = ReceiptContent(parameters: .fake(), lineItems: [], cartTotals: [], orderNote: nil)
        let storeInformation = ReceiptStoreInformation(storeName: "My Store",
                                                       storeAddress: nil,
                                                       phone: nil,
                                                       email: nil,
                                                       refundReturnsPolicy: nil)

        // When
        try await sut.printReceipt(content: content, storeInformation: storeInformation, cardDetails: nil)

        // Then
        // The service renders the receipt to text in this layer, so the backend receives finished text
        // (here including the store header) rather than receipt content.
        #expect(printerDiscoveryService.printedText?.contains("My Store") == true)
    }

    @Test func test_printReceipt_when_service_throws_then_propagates_error() async {
        // Given
        let sut = makeService()
        printerDiscoveryService.printError = SampleError.connectionFailed
        let content = ReceiptContent(parameters: .fake(), lineItems: [], cartTotals: [], orderNote: nil)

        // When / Then
        await #expect(throws: SampleError.connectionFailed) {
            try await sut.printReceipt(content: content, storeInformation: .empty, cardDetails: nil)
        }
    }

    @Test func test_printReceipt_with_order_assembles_content_and_forwards_rendered_text() async throws {
        // Given
        let sut = makeService()
        let order = Order.fake().copy(orderID: 42, currency: "USD", total: "10.00")
        let storeInformation = ReceiptStoreInformation(storeName: "My Store",
                                                       storeAddress: nil,
                                                       phone: nil,
                                                       email: nil,
                                                       refundReturnsPolicy: nil)

        // When — the order-based path assembles the receipt content from the order internally.
        try await sut.printReceipt(order: order, storeInformation: storeInformation, cardDetails: nil, cashDetails: nil)

        // Then — finished text (store header, order number, amount paid) reaches the backend.
        let printedText = try #require(printerDiscoveryService.printedText)
        #expect(printedText.contains("My Store"))
        #expect(printedText.contains("42"))
        #expect(printedText.contains("10.00"))
    }

    @Test func test_printReceipt_with_order_when_store_uses_right_symbol_and_comma_decimals_then_formats_amounts_with_store_settings() async throws {
        // Given
        let currencySettings = CurrencySettings(currencyCode: .EUR,
                                                currencyPosition: .rightSpace,
                                                thousandSeparator: ".",
                                                decimalSeparator: ",",
                                                numberOfDecimals: 2)
        let sut = makeService(currencySettings: currencySettings)
        let items = [OrderItem.fake().copy(name: "Coffee", quantity: 1, subtotal: "1234.5"),
                     OrderItem.fake().copy(name: "Tea", quantity: 1, subtotal: "10")]
        let order = Order.fake().copy(orderID: 42, currency: "EUR", total: "1244.50", items: items)

        // When
        try await sut.printReceipt(order: order, storeInformation: .empty, cardDetails: nil, cashDetails: nil)

        // Then
        let printedText = try #require(printerDiscoveryService.printedText)
        #expect(printedText.contains("1.234,50\u{00a0}€"))
        #expect(printedText.contains("10,00\u{00a0}€"))
        #expect(printedText.contains("1.244,50\u{00a0}€"))
        #expect(printedText.contains("€1") == false)
    }

    @Test func test_printReceipt_with_order_when_currency_settings_change_after_creation_then_uses_updated_settings() async throws {
        // Given
        let currencySettings = CurrencySettings()
        let sut = makeService(currencySettings: currencySettings)
        let items = [OrderItem.fake().copy(name: "Coffee", quantity: 1, subtotal: "1234")]
        try await sut.printReceipt(order: Order.fake().copy(orderID: 42, currency: "USD", total: "1234", items: items),
                                   storeInformation: .empty,
                                   cardDetails: nil,
                                   cashDetails: nil)
        let textBeforeSwitch = try #require(printerDiscoveryService.printedText)

        // When
        // Store switches update the shared settings instance in place.
        currencySettings.currencyCode = .EUR
        currencySettings.currencyPosition = .rightSpace
        currencySettings.groupingSeparator = "."
        currencySettings.decimalSeparator = ","
        currencySettings.fractionDigits = 0
        try await sut.printReceipt(order: Order.fake().copy(orderID: 43, currency: "EUR", total: "1234", items: items),
                                   storeInformation: .empty,
                                   cardDetails: nil,
                                   cashDetails: nil)

        // Then
        #expect(textBeforeSwitch.contains("$1,234.00"))
        let printedText = try #require(printerDiscoveryService.printedText)
        #expect(printedText.contains("1.234\u{00a0}€"))
        #expect(printedText.contains("1.234,00") == false)
        #expect(printedText.contains("$") == false)
    }

    @Test func test_printReceipt_with_order_when_card_details_present_then_prints_brand_and_last4() async throws {
        // Given
        let sut = makeService()
        let order = Order.fake().copy(orderID: 42, currency: "USD", total: "10.00")
        let cardDetails = CardPresentTransactionDetails(last4: "4242",
                                                        expMonth: 12,
                                                        expYear: 2030,
                                                        cardholderName: nil,
                                                        brand: .visa,
                                                        generatedCard: nil,
                                                        receipt: nil,
                                                        emvAuthData: nil,
                                                        wallet: nil,
                                                        network: nil)

        // When
        try await sut.printReceipt(order: order, storeInformation: .empty, cardDetails: cardDetails, cashDetails: nil)

        // Then
        let printedText = try #require(printerDiscoveryService.printedText)
        #expect(printedText.contains(CardBrand.visa.displayName))
        #expect(printedText.contains("4242"))
    }

    @Test func test_printReceipt_with_order_when_card_details_absent_then_prints_order_payment_method_title() async throws {
        // Given
        let sut = makeService()
        let order = Order.fake().copy(orderID: 42, currency: "USD", total: "10.00", paymentMethodTitle: "Pay in Person")

        // When
        try await sut.printReceipt(order: order, storeInformation: .empty, cardDetails: nil, cashDetails: nil)

        // Then
        let printedText = try #require(printerDiscoveryService.printedText)
        #expect(printedText.contains("Payment Method\nPay in Person\n"))
    }

    @Test func test_printReceipt_with_order_when_cash_details_present_then_prints_them_below_amount_paid_with_store_settings() async throws {
        // Given
        let currencySettings = CurrencySettings(currencyCode: .EUR,
                                                currencyPosition: .rightSpace,
                                                thousandSeparator: ".",
                                                decimalSeparator: ",",
                                                numberOfDecimals: 2)
        let sut = makeService(currencySettings: currencySettings)
        let order = Order.fake().copy(orderID: 42, currency: "EUR", total: "1244.50")
        let cashDetails = ReceiptCashDetails(received: 1250, changeDue: Decimal(string: "5.5")!)

        // When
        try await sut.printReceipt(order: order, storeInformation: .empty, cardDetails: nil, cashDetails: cashDetails)

        // Then
        let lines = try #require(printerDiscoveryService.printedText).components(separatedBy: "\n")
        let amountPaidIndex = try #require(lines.firstIndex { $0.hasPrefix("Amount Paid") })
        let cashLines = lines[(amountPaidIndex + 1)...].prefix(2).map { $0.split(separator: " ").joined(separator: " ") }
        #expect(cashLines == ["Cash received 1.250,00\u{00a0}€", "Change due 5,50\u{00a0}€"])
    }

    @Test func test_printReceipt_with_order_when_store_timezone_differs_from_device_then_prints_paid_date_in_store_timezone() async throws {
        // Given
        // 2023-11-14 22:13:20 UTC: already Nov 15 in Bangkok, still Nov 14 in Honolulu.
        let datePaid = Date(timeIntervalSince1970: 1_700_000_000)
        let storeTimeZone = try #require(TimeZone(identifier: "Asia/Bangkok"))
        let otherTimeZone = try #require(TimeZone(identifier: "Pacific/Honolulu"))
        let sut = makeService(siteTimezone: storeTimeZone)
        let order = Order.fake().copy(orderID: 42, currency: "USD", datePaid: datePaid, total: "10.00")

        // When
        try await sut.printReceipt(order: order, storeInformation: .empty, cardDetails: nil, cashDetails: nil)

        // Then
        let printedText = try #require(printerDiscoveryService.printedText)
        let storeDate = ReceiptTextRenderer.makeDateFormatter(timeZone: storeTimeZone).string(from: datePaid)
        let otherDate = ReceiptTextRenderer.makeDateFormatter(timeZone: otherTimeZone).string(from: datePaid)
        #expect(printedText.contains(storeDate))
        #expect(printedText.contains(otherDate) == false)
    }

    @Test func test_printReceipt_with_order_when_service_throws_then_propagates_error() async {
        // Given
        let sut = makeService()
        printerDiscoveryService.printError = SampleError.connectionFailed
        let order = Order.fake().copy(orderID: 42, currency: "USD", total: "10.00")

        // When / Then
        await #expect(throws: SampleError.connectionFailed) {
            try await sut.printReceipt(order: order, storeInformation: .empty, cardDetails: nil, cashDetails: nil)
        }
    }
}

private extension ReceiptPrinterServiceTests {
    func makeService(currencySettings: CurrencySettings = CurrencySettings(),
                     siteTimezone: TimeZone = .gmt) -> ReceiptPrinterService {
        ReceiptPrinterService(printerDiscoveryService: printerDiscoveryService,
                              currencySettings: currencySettings,
                              siteTimezone: siteTimezone)
    }

    enum SampleError: Error, Equatable {
        case connectionFailed
    }
}
