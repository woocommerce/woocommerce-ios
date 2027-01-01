import Foundation
import Hardware
import Networking
import WooFoundation

/// Provides receipt-printer capabilities to callers: device discovery and the connection lifecycle.
///
/// Manufacturer-agnostic. The concrete service owns the only reference to the printer SDK in the
/// Yosemite layer, so the app target and the POS module reach printers without importing Hardware.
public protocol ReceiptPrinterServiceProtocol: AnyObject {
    /// Streams the printer connection status. Each call returns its own stream, which replays the
    /// current status immediately on subscription and then emits every subsequent change.
    func connectionStatusUpdates() -> AsyncStream<PrinterConnectionStatus>

    /// Streams the connected printer's status, `nil` while no printer is connected. Each call returns its own stream,
    /// which replays the current value immediately on subscription and then emits every subsequent change.
    func printerStatusUpdates() -> AsyncStream<PrinterStatus?>

    /// Streams whether the device's Bluetooth is on, starting with the current state. Subscribing can show the
    /// Bluetooth permission prompt when the merchant hasn't been asked yet, as discovery does.
    func bluetoothRadioStateUpdates() -> AsyncStream<BluetoothRadioState>

    /// Starts discovering available printers, emitting each device as it is found.
    func discover() -> AsyncThrowingStream<PrinterDevice, Error>

    /// Stops the current printer discovery.
    func stopDiscovery() async

    /// Connects to the given printer.
    func connect(to printer: PrinterDevice) async throws

    /// Disconnects from the currently connected printer, if any.
    func disconnect() async

    /// Prints a receipt on the connected printer.
    ///
    /// `cardDetails` are included in the printed card/EMV block when present; pass `nil` for
    /// cash and other payment methods so the receipt prints without card fields.
    /// A connection failure disconnects the printer before the error is thrown.
    func printReceipt(content: ReceiptContent,
                      storeInformation: ReceiptStoreInformation,
                      cardDetails: CardPresentTransactionDetails?) async throws

    /// Prints a receipt for the given order on the connected printer.
    ///
    /// Assembles the receipt content from the order (line items, totals, note) so callers that
    /// only hold an `Order` — like POS — don't have to build Hardware receipt parameters.
    /// `cardDetails` follow the same rules as in `printReceipt(content:storeInformation:cardDetails:)`.
    /// A connection failure disconnects the printer before the error is thrown.
    func printReceipt(order: Order,
                      storeInformation: ReceiptStoreInformation,
                      cardDetails: CardPresentTransactionDetails?) async throws
}

/// Default `ReceiptPrinterServiceProtocol`, backed by an injected Hardware discovery service.
///
/// Renders the receipt to text in this layer and hands the finished text to the Hardware backend,
/// keeping all receipt content and layout out of the printer SDK.
public final class ReceiptPrinterService: ReceiptPrinterServiceProtocol {
    private let printerDiscoveryService: PrinterDiscoveryService
    private let receiptTextRenderer: ReceiptTextRenderer
    private let currencyFormatter: CurrencyFormatter
    private let contentAssembler: ReceiptContentAssembler

    /// `currencySettings` should be the store's shared instance: store switches update it in place,
    /// so receipts keep using the current store's separators, decimals and symbol position.
    /// `siteTimezone` is the store's timezone, used for the paid date.
    public init(printerDiscoveryService: PrinterDiscoveryService,
                currencySettings: CurrencySettings,
                siteTimezone: TimeZone) {
        let currencyFormatter = CurrencyFormatter(currencySettings: currencySettings)
        self.printerDiscoveryService = printerDiscoveryService
        self.receiptTextRenderer = ReceiptTextRenderer(dateFormatter: ReceiptTextRenderer.makeDateFormatter(timeZone: siteTimezone))
        self.currencyFormatter = currencyFormatter
        self.contentAssembler = ReceiptContentAssembler(currencyFormatter: currencyFormatter)
    }

    public func connectionStatusUpdates() -> AsyncStream<PrinterConnectionStatus> {
        printerDiscoveryService.connectionStatusUpdates()
    }

    public func printerStatusUpdates() -> AsyncStream<PrinterStatus?> {
        printerDiscoveryService.printerStatusUpdates()
    }

    public func bluetoothRadioStateUpdates() -> AsyncStream<BluetoothRadioState> {
        printerDiscoveryService.bluetoothRadioStateUpdates()
    }

    public func discover() -> AsyncThrowingStream<PrinterDevice, Error> {
        printerDiscoveryService.discover()
    }

    public func stopDiscovery() async {
        await printerDiscoveryService.stopDiscovery()
    }

    public func connect(to printer: PrinterDevice) async throws {
        try await printerDiscoveryService.connect(to: printer)
    }

    public func disconnect() async {
        await printerDiscoveryService.disconnect()
    }

    public func printReceipt(content: ReceiptContent,
                             storeInformation: ReceiptStoreInformation,
                             cardDetails: CardPresentTransactionDetails?) async throws {
        let text = receiptTextRenderer.makeReceiptText(content: content,
                                                       storeInformation: storeInformation,
                                                       cardDetails: cardDetails)
        try await printerDiscoveryService.printReceipt(text: text)
    }

    public func printReceipt(order: Order,
                             storeInformation: ReceiptStoreInformation,
                             cardDetails: CardPresentTransactionDetails?) async throws {
        let parameters = receiptParameters(for: order)
        let content = contentAssembler.makeContent(order: order, parameters: parameters, removingHtml: true)
        try await printReceipt(content: content, storeInformation: storeInformation, cardDetails: cardDetails)
    }

    private func receiptParameters(for order: Order) -> CardPresentReceiptParameters {
        let formattedAmount = currencyFormatter.formatAmount(order.total, with: order.currency) ?? order.total
        return CardPresentReceiptParameters(amount: 0,
                                            formattedAmount: formattedAmount,
                                            currency: order.currency,
                                            date: order.datePaid ?? order.dateCreated,
                                            storeName: nil,
                                            cardDetails: Self.placeholderCardDetails,
                                            orderID: order.orderID)
    }

    /// `CardPresentReceiptParameters.cardDetails` is non-optional, but the order-based path receives
    /// card details separately. The renderer reads the separate `cardDetails:` argument, never
    /// `parameters.cardDetails`, so this value only satisfies the type.
    private static let placeholderCardDetails = CardPresentTransactionDetails(last4: "",
                                                                              expMonth: 0,
                                                                              expYear: 0,
                                                                              cardholderName: nil,
                                                                              brand: .unknown,
                                                                              generatedCard: nil,
                                                                              receipt: nil,
                                                                              emvAuthData: nil,
                                                                              wallet: nil,
                                                                              network: nil)
}
