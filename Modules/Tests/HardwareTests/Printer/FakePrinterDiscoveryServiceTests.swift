#if DEBUG
import Testing
import Foundation
@testable import Hardware

@Suite(.timeLimit(.minutes(5)))
struct FakePrinterDiscoveryServiceTests {
    private let printer = PrinterDevice(id: "fake-printer-1", name: "Fake printer 1")

    // MARK: - Launch argument

    @Test func test_init_launchArguments_when_argument_is_absent_then_returns_nil() {
        // Given
        let arguments = ["-simulate-stripe-card-reader"]

        // When
        let scenario = FakePrinterScenario(launchArguments: arguments)

        // Then
        #expect(scenario == nil)
    }

    @Test(arguments: FakePrinterScenario.allCases)
    func test_init_launchArguments_when_scenario_follows_argument_then_returns_that_scenario(_ expected: FakePrinterScenario) {
        // Given
        let arguments = ["-fake-receipt-printer", expected.rawValue]

        // When
        let scenario = FakePrinterScenario(launchArguments: arguments)

        // Then
        #expect(scenario == expected)
    }

    @Test(arguments: [["-fake-receipt-printer"], ["-fake-receipt-printer", "unknown"]])
    func test_init_launchArguments_when_scenario_is_missing_or_unknown_then_returns_onePrinter(_ arguments: [String]) {
        // When
        let scenario = FakePrinterScenario(launchArguments: arguments)

        // Then
        #expect(scenario == .onePrinter)
    }

    // MARK: - Discovery

    @Test(arguments: zip([FakePrinterScenario.noPrinters, .onePrinter, .severalPrinters], [0, 1, 3]))
    func test_discover_when_scenario_is_set_then_yields_its_printers(_ scenario: FakePrinterScenario, expectedCount: Int) async throws {
        // Given
        let service = FakePrinterDiscoveryService(scenario: scenario, delay: .zero)

        // When
        let found = try await discoveredPrinters(from: service)

        // Then
        #expect(found.count == expectedCount)
        #expect(Set(found.map(\.id)).count == expectedCount)
    }

    @Test func test_discover_when_scenario_is_bluetoothOff_then_fails_until_bluetooth_turns_on() async throws {
        // Given
        let service = FakePrinterDiscoveryService(scenario: .bluetoothOff, delay: .zero)

        // When
        await #expect(throws: PrinterError.discoveryFailure) {
            _ = try await discoveredPrinters(from: service)
        }
        var states: [BluetoothRadioState] = []
        for await state in service.bluetoothRadioStateUpdates() {
            states.append(state)
            if state == .poweredOn {
                break
            }
        }
        let found = try await discoveredPrinters(from: service)

        // Then
        #expect(states == [.poweredOff, .poweredOn])
        #expect(found == [printer])
    }

    // MARK: - Connect

    @Test func test_connect_when_scenario_is_onePrinter_then_reports_connecting_then_connected() async throws {
        // Given
        let service = FakePrinterDiscoveryService(scenario: .onePrinter, delay: .zero)
        var statuses = service.connectionStatusUpdates().makeAsyncIterator()
        let initialStatus = await statuses.next()

        // When
        try await service.connect(to: printer)

        // Then
        let connecting = await statuses.next()
        let connected = await statuses.next()
        #expect(initialStatus == .idle)
        #expect(connecting == .connecting)
        #expect(connected == .connected(printer))
    }

    @Test func test_connect_when_scenario_is_connectFails_then_first_attempt_fails_and_retry_connects() async throws {
        // Given
        let service = FakePrinterDiscoveryService(scenario: .connectFails, delay: .zero)
        var statuses = service.connectionStatusUpdates().makeAsyncIterator()
        _ = await statuses.next()

        // When / Then
        await #expect(throws: PrinterError.connectionLost(detail: "Fake printer failed to connect")) {
            try await service.connect(to: printer)
        }
        let connecting = await statuses.next()
        let disconnected = await statuses.next()
        #expect(connecting == .connecting)
        #expect(disconnected == .disconnected)

        try await service.connect(to: printer)
        _ = await statuses.next()
        let connected = await statuses.next()
        #expect(connected == .connected(printer))
    }

    // MARK: - Print

    @Test func test_printReceipt_when_no_printer_connected_then_throws_printerNotConnected() async {
        // Given
        let service = FakePrinterDiscoveryService(scenario: .onePrinter, delay: .zero)

        // When / Then
        await #expect(throws: PrinterError.printerNotConnected) {
            try await service.printReceipt(text: "My Store")
        }
    }

    @Test func test_printReceipt_when_scenario_is_onePrinter_and_connected_then_succeeds() async throws {
        // Given
        let service = FakePrinterDiscoveryService(scenario: .onePrinter, delay: .zero)
        try await service.connect(to: printer)

        // When / Then
        try await service.printReceipt(text: "My Store")
    }

    @Test(arguments: zip([FakePrinterScenario.paperEmpty, .coverOpen, .printFails],
                         [PrinterError.paperEmpty, .coverOpen, .printFailed(detail: "Fake printer failed to print")]))
    func test_printReceipt_when_scenario_scripts_a_printer_fault_then_first_print_fails_and_retry_succeeds(
        _ scenario: FakePrinterScenario,
        expectedError: PrinterError
    ) async throws {
        // Given
        let service = FakePrinterDiscoveryService(scenario: scenario, delay: .zero)
        try await service.connect(to: printer)

        // When / Then
        await #expect(throws: expectedError) {
            try await service.printReceipt(text: "My Store")
        }
        try await service.printReceipt(text: "My Store")
    }

    @Test func test_printReceipt_when_scenario_is_offline_then_disconnects_and_throws_connectionLost() async throws {
        // Given
        let service = FakePrinterDiscoveryService(scenario: .offline, delay: .zero)
        try await service.connect(to: printer)
        var statuses = service.connectionStatusUpdates().makeAsyncIterator()
        let initialStatus = await statuses.next()

        // When
        await #expect(throws: PrinterError.connectionLost(detail: "Fake printer went offline")) {
            try await service.printReceipt(text: "My Store")
        }

        // Then
        let disconnecting = await statuses.next()
        let disconnected = await statuses.next()
        #expect(initialStatus == .connected(printer))
        #expect(disconnecting == .disconnecting)
        #expect(disconnected == .disconnected)
        await #expect(throws: PrinterError.printerNotConnected) {
            try await service.printReceipt(text: "My Store")
        }
    }

    @Test func test_printReceipt_when_offline_printer_is_reconnected_then_retry_succeeds() async throws {
        // Given
        let service = FakePrinterDiscoveryService(scenario: .offline, delay: .zero)
        try await service.connect(to: printer)
        await #expect(throws: PrinterError.self) {
            try await service.printReceipt(text: "My Store")
        }

        // When
        try await service.connect(to: printer)

        // Then
        try await service.printReceipt(text: "My Store")
    }

    // MARK: - Printer status

    @Test func test_printerStatusUpdates_when_scenario_is_onePrinter_then_reports_ready_without_firmware_until_disconnect() async throws {
        // Given
        let service = FakePrinterDiscoveryService(scenario: .onePrinter, delay: .zero)
        var statuses = service.printerStatusUpdates().makeAsyncIterator()
        let beforeConnect = await statuses.next()

        // When
        try await service.connect(to: printer)
        let onConnect = await statuses.next()
        await service.disconnect()
        let afterDisconnect = await statuses.next()

        // Then
        #expect(beforeConnect == .some(nil))
        #expect(onConnect == PrinterStatus(paper: .ready, isCoverOpen: false, firmwareVersion: nil))
        #expect(afterDisconnect == .some(nil))
    }

    @Test func test_printerStatusUpdates_when_scenario_is_statusChanges_then_reports_firmware_and_cycles_every_status() async throws {
        // Given
        let service = FakePrinterDiscoveryService(scenario: .statusChanges, delay: .milliseconds(1))
        var statuses = service.printerStatusUpdates().makeAsyncIterator()
        _ = await statuses.next()

        // When
        try await service.connect(to: printer)
        var received: [PrinterStatus?] = []
        for _ in 0..<5 {
            received.append(await statuses.next().flatMap { $0 })
        }
        await service.disconnect()

        // Then
        let firmwareVersion = "1.0 (fake)"
        #expect(received == [
            PrinterStatus(paper: .ready, isCoverOpen: false, firmwareVersion: firmwareVersion),
            PrinterStatus(paper: .nearEmpty, isCoverOpen: false, firmwareVersion: firmwareVersion),
            PrinterStatus(paper: .empty, isCoverOpen: false, firmwareVersion: firmwareVersion),
            PrinterStatus(paper: .ready, isCoverOpen: true, firmwareVersion: firmwareVersion),
            PrinterStatus(paper: .ready, isCoverOpen: false, firmwareVersion: firmwareVersion)
        ])
    }
}

private extension FakePrinterDiscoveryServiceTests {
    func discoveredPrinters(from service: FakePrinterDiscoveryService) async throws -> [PrinterDevice] {
        var found: [PrinterDevice] = []
        for try await device in service.discover() {
            found.append(device)
        }
        return found
    }
}
#endif
