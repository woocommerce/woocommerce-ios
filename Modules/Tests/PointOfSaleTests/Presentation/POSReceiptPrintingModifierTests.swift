import SwiftUI
import Testing
import struct Yosemite.Order
import struct Yosemite.PrinterDevice
import enum Yosemite.PrinterError
@testable import PointOfSale

@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct POSReceiptPrintingModifierTests {
    private let printer = MockReceiptPrinterService()
    private let modalManager = POSModalManager()
    private let printerController: POSPrinterConnectionController
    private let posModel: PointOfSaleAggregateModel

    init() {
        printerController = POSPrinterConnectionController(service: printer,
                                                          analytics: MockPOSAnalytics(),
                                                          bluetoothAuthorizationProvider: MockBluetoothAuthorizationProvider())
        let settingsController = MockPOSSettingsController()
        settingsController.printerConnectionController = printerController
        posModel = POSPreviewHelpers.makePreviewAggregateModel(settingsController: settingsController, receiptPrinter: printer)
    }

    @Test func test_retry_when_it_opens_printer_setup_then_next_failure_waits_until_setup_closes() async throws {
        // Given two orders whose receipts failed to print, with the first failure on screen
        let host = POSReceiptPrintingHost(posModel: posModel, modalManager: modalManager)
        defer { host.close() }
        await waitUntil { host.isOnScreen }
        printer.emitConnectionStatus(.connected(PrinterDevice(id: "1", name: "Star TSP100")))
        await waitUntil { printerController.isConnected }
        await failToPrint(orderID: 42, error: .paperEmpty, in: host)
        await waitUntil { presentedDialog?.title == POSPrintReceiptFailure.paperEmpty.title }
        await failToPrint(orderID: 43, error: .coverOpen, in: host)
        #expect(presentedDialog?.title == POSPrintReceiptFailure.paperEmpty.title)
        printer.emitConnectionStatus(.disconnected)
        await waitUntil { !printerController.isConnected }

        // When
        try #require(presentedDialog).primaryAction.action()

        // Then
        await waitUntil { modalManager.style == .receiptPrinterSetup }

        // When
        modalManager.dismiss()

        // Then
        await waitUntil { presentedDialog?.title == POSPrintReceiptFailure.coverOpen.title }
    }

    @Test func test_retry_when_it_prints_then_next_failure_is_shown() async throws {
        // Given two orders whose receipts failed to print, with the first failure on screen
        let host = POSReceiptPrintingHost(posModel: posModel, modalManager: modalManager)
        defer { host.close() }
        await waitUntil { host.isOnScreen }
        printer.emitConnectionStatus(.connected(PrinterDevice(id: "1", name: "Star TSP100")))
        await waitUntil { printerController.isConnected }
        await failToPrint(orderID: 42, error: .paperEmpty, in: host)
        await waitUntil { presentedDialog?.title == POSPrintReceiptFailure.paperEmpty.title }
        await failToPrint(orderID: 43, error: .coverOpen, in: host)
        printer.printError = nil

        // When
        try #require(presentedDialog).primaryAction.action()

        // Then
        await waitUntil { presentedDialog?.title == POSPrintReceiptFailure.coverOpen.title }
        await waitUntil { printer.printedOrder?.orderID == 42 }
    }

    @Test func test_print_when_it_fails_while_emailing_another_receipt_then_failure_waits_until_email_screen_closes() async throws {
        // Given
        let host = POSReceiptPrintingHost(posModel: posModel, modalManager: modalManager)
        defer { host.close() }
        await waitUntil { host.isOnScreen }
        printer.emitConnectionStatus(.connected(PrinterDevice(id: "1", name: "Star TSP100")))
        await waitUntil { printerController.isConnected }
        host.navigation.path = [.emailReceipt]

        // When
        await failToPrint(orderID: 42, error: .paperEmpty, in: host)
        try await Task.sleep(for: .milliseconds(200))

        // Then
        #expect(!modalManager.isPresented)

        // When
        host.navigation.path = []

        // Then
        await waitUntil { presentedDialog?.title == POSPrintReceiptFailure.paperEmpty.title }
    }
}

private extension POSReceiptPrintingModifierTests {
    var presentedDialog: POSDialog? {
        guard modalManager.style == .dialog else { return nil }
        return firstDescendant(of: modalManager.getContent())
    }

    /// `POSDialogView` can't be tapped in a unit test, so its actions are read from the presented content.
    func firstDescendant<Value>(of root: Any, depth: Int = 0) -> Value? {
        if let value = root as? Value { return value }
        guard depth < 12 else { return nil }
        for child in Mirror(reflecting: root).children {
            if let value: Value = firstDescendant(of: child.value, depth: depth + 1) { return value }
        }
        return nil
    }

    func failToPrint(orderID: Int64, error: PrinterError, in host: POSReceiptPrintingHost) async {
        printer.printError = error
        let receipt = POSPrintableReceipt(order: Order.fake().copy(orderID: orderID), cardDetails: nil, cashDetails: nil, scanToPayTitleWrite: nil)
        await withCheckedContinuation { continuation in
            host.printReceipt(POSReceiptPrintRequest(receipt: receipt, updateButtonState: { state in
                if state == .idle { continuation.resume() }
            }))
        }
    }

    func waitUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0..<1000 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition(), sourceLocation: sourceLocation)
    }
}

/// Shows the modifier in a window, because SwiftUI only runs `onChange` for a view on screen.
/// Without `posRootModal()` the modals are not drawn: drawing them slows the whole run enough to fail tests with short timeouts.
@MainActor
private final class POSReceiptPrintingHost {
    private final class Captured {
        var printReceipt: POSPrintReceiptAction?
    }

    @Observable
    final class Navigation {
        var path: [POSNavigationDestination] = []
    }

    private struct Root: View {
        @Bindable var navigation: Navigation
        let captured: Captured

        var body: some View {
            Screen(captured: captured)
                .posReceiptPrinting(router: POSNavigationRouter(navigationPath: $navigation.path))
        }
    }

    private struct Screen: View {
        @Environment(\.posPrintReceipt) private var printReceipt
        let captured: Captured

        var body: some View {
            Color.clear.onAppear { captured.printReceipt = printReceipt }
        }
    }

    let navigation = Navigation()
    private let captured = Captured()
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1194, height: 834))

    init(posModel: PointOfSaleAggregateModel, modalManager: POSModalManager) {
        let view = Root(navigation: navigation, captured: captured)
            .environment(posModel)
            .environmentObject(modalManager)
            .environmentObject(POSSheetManager())
            .environmentObject(POSFullScreenCoverManager())
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
    }

    var isOnScreen: Bool { captured.printReceipt != nil }

    func printReceipt(_ request: POSReceiptPrintRequest) {
        captured.printReceipt?(request)
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}
