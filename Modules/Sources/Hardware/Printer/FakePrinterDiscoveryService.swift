#if DEBUG
import Foundation

/// The scripted behaviour of `FakePrinterDiscoveryService`, picked with `-fake-receipt-printer <scenario>`.
///
/// A scripted connect or print failure happens once, then the fake behaves like a working printer, the way a real
/// one does after the merchant fixes it. Relaunch the app to see the failure again.
public enum FakePrinterScenario: String, CaseIterable, Sendable {
    case noPrinters = "no-printers"
    case onePrinter = "one-printer"
    case severalPrinters = "several-printers"
    case connectFails = "connect-fails"
    case paperEmpty = "paper-empty"
    case coverOpen = "cover-open"
    case offline
    case printFails = "print-fails"
    /// Reports a firmware version, then cycles through every printer status while connected.
    case statusChanges = "status-changes"
    /// Searches fail because Bluetooth is off, until it turns on by itself a few seconds after the first one.
    case bluetoothOff = "bluetooth-off"

    public static let launchArgument = "-fake-receipt-printer"

    /// `nil` when the launch argument is absent. A missing or unknown scenario after it falls back to `onePrinter`.
    public init?(launchArguments: [String]) {
        guard let index = launchArguments.firstIndex(of: Self.launchArgument) else {
            return nil
        }
        let value = launchArguments.indices.contains(index + 1) ? launchArguments[index + 1] : nil
        guard let value, let scenario = FakePrinterScenario(rawValue: value) else {
            let validValues = Self.allCases.map(\.rawValue).joined(separator: ", ")
            DDLogWarn("🖨️ Unknown fake printer scenario \(value ?? "(none)"), using one-printer. Valid scenarios: \(validValues)")
            self = .onePrinter
            return
        }
        self = scenario
    }

    var printers: [PrinterDevice] {
        let count: Int
        switch self {
        case .noPrinters:
            count = 0
        case .severalPrinters:
            count = 3
        case .onePrinter, .connectFails, .paperEmpty, .coverOpen, .offline, .printFails, .statusChanges, .bluetoothOff:
            count = 1
        }
        return (0..<count).map { PrinterDevice(id: "fake-printer-\($0 + 1)", name: "Fake printer \($0 + 1)") }
    }

    var connectFailure: PrinterError? {
        switch self {
        case .connectFails:
            return .connectionLost(detail: "Fake printer failed to connect")
        case .noPrinters, .onePrinter, .severalPrinters, .paperEmpty, .coverOpen, .offline, .printFails, .statusChanges, .bluetoothOff:
            return nil
        }
    }

    var printFailure: PrinterError? {
        switch self {
        case .paperEmpty:
            return .paperEmpty
        case .coverOpen:
            return .coverOpen
        case .offline:
            return .connectionLost(detail: "Fake printer went offline")
        case .printFails:
            return .printFailed(detail: "Fake printer failed to print")
        case .noPrinters, .onePrinter, .severalPrinters, .connectFails, .statusChanges, .bluetoothOff:
            return nil
        }
    }

    /// The statuses a connected fake printer reports: the first on connect, then the rest in a loop.
    var printerStatuses: [PrinterStatus] {
        let ready = PrinterStatus(paper: .ready, isCoverOpen: false, firmwareVersion: nil)
        guard self == .statusChanges else {
            return [ready]
        }
        let firmwareVersion = "1.0 (fake)"
        return [
            PrinterStatus(paper: .ready, isCoverOpen: false, firmwareVersion: firmwareVersion),
            PrinterStatus(paper: .nearEmpty, isCoverOpen: false, firmwareVersion: firmwareVersion),
            PrinterStatus(paper: .empty, isCoverOpen: false, firmwareVersion: firmwareVersion),
            PrinterStatus(paper: .ready, isCoverOpen: true, firmwareVersion: firmwareVersion)
        ]
    }
}

/// A `PrinterDiscoveryService` that follows a `FakePrinterScenario` instead of talking to a Star printer, so the POS
/// receipt printing flow can be tried without one, simulator included. Logs each receipt's text to the console.
public final class FakePrinterDiscoveryService: PrinterDiscoveryService {
    private let state: FakePrinterState

    /// - Parameter delay: how long each discovered printer, connect and print takes, so the UI shows its in-progress states.
    public init(scenario: FakePrinterScenario, delay: Duration = .seconds(1)) {
        state = FakePrinterState(scenario: scenario, delay: delay)
        DDLogInfo("🖨️ Using the fake receipt printer: \(scenario.rawValue)")
    }

    public func connectionStatusUpdates() -> AsyncStream<PrinterConnectionStatus> {
        AsyncStream { [state] continuation in
            let id = UUID()
            Task {
                await state.addStatusObserver(id: id, continuation: continuation)
            }
            continuation.onTermination = { _ in
                Task { await state.removeStatusObserver(id: id) }
            }
        }
    }

    public func printerStatusUpdates() -> AsyncStream<PrinterStatus?> {
        AsyncStream { [state] continuation in
            let id = UUID()
            Task {
                await state.addPrinterStatusObserver(id: id, continuation: continuation)
            }
            continuation.onTermination = { _ in
                Task { await state.removePrinterStatusObserver(id: id) }
            }
        }
    }

    public func bluetoothRadioStateUpdates() -> AsyncStream<BluetoothRadioState> {
        AsyncStream { [state] continuation in
            let task = Task {
                await state.reportBluetooth(to: continuation)
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public func discover() -> AsyncThrowingStream<PrinterDevice, Error> {
        AsyncThrowingStream { [state] continuation in
            let task = Task {
                await state.runDiscovery(emitting: continuation)
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public func stopDiscovery() async {
        await state.stopDiscovery()
    }

    public func connect(to device: PrinterDevice) async throws {
        try await state.connect(to: device)
    }

    public func disconnect() async {
        await state.disconnect()
    }

    public func printReceipt(text: String) async throws {
        try await state.printReceipt(text: text)
    }
}

private actor FakePrinterState {
    private let printers: [PrinterDevice]
    private let delay: Duration
    private var pendingConnectFailure: PrinterError?
    private var pendingPrintFailure: PrinterError?

    private var connectedPrinter: PrinterDevice?
    private var connectionStatus: PrinterConnectionStatus = .idle
    private var statusObservers: [UUID: AsyncStream<PrinterConnectionStatus>.Continuation] = [:]

    private let printerStatuses: [PrinterStatus]
    private var printerStatus: PrinterStatus?
    private var printerStatusObservers: [UUID: AsyncStream<PrinterStatus?>.Continuation] = [:]
    private var statusCycleTask: Task<Void, Never>?

    /// Bumped by every discovery and `stopDiscovery()`, so a scan that is stopped or superseded ends.
    private var discoveryGeneration = 0

    private var isBluetoothOn: Bool

    init(scenario: FakePrinterScenario, delay: Duration) {
        printers = scenario.printers
        self.delay = delay
        pendingConnectFailure = scenario.connectFailure
        pendingPrintFailure = scenario.printFailure
        printerStatuses = scenario.printerStatuses
        isBluetoothOn = scenario != .bluetoothOff
    }

    deinit {
        statusCycleTask?.cancel()
    }

    func addPrinterStatusObserver(id: UUID, continuation: AsyncStream<PrinterStatus?>.Continuation) {
        // A stream cancelled before this hop has already run its removal, so storing it would leak the observer.
        if case .terminated = continuation.yield(printerStatus) {
            return
        }
        printerStatusObservers[id] = continuation
    }

    func removePrinterStatusObserver(id: UUID) {
        printerStatusObservers[id] = nil
    }

    func addStatusObserver(id: UUID, continuation: AsyncStream<PrinterConnectionStatus>.Continuation) {
        statusObservers[id] = continuation
        continuation.yield(connectionStatus)
    }

    func removeStatusObserver(id: UUID) {
        statusObservers[id] = nil
    }

    func reportBluetooth(to continuation: AsyncStream<BluetoothRadioState>.Continuation) async {
        if !isBluetoothOn {
            continuation.yield(.poweredOff)
            do {
                try await Task.sleep(for: delay * 5)
            } catch {
                return
            }
            isBluetoothOn = true
            DDLogInfo("🖨️ Fake Bluetooth turned on")
        }
        continuation.yield(.poweredOn)
    }

    func runDiscovery(emitting out: AsyncThrowingStream<PrinterDevice, Error>.Continuation) async {
        guard isBluetoothOn else {
            DDLogError("🖨️ Fake printer discovery failed: Bluetooth is off")
            out.finish(throwing: PrinterError.discoveryFailure)
            return
        }
        discoveryGeneration += 1
        let generation = discoveryGeneration
        defer {
            out.finish()
        }
        do {
            for printer in printers {
                try await Task.sleep(for: delay)
                guard generation == discoveryGeneration else {
                    return
                }
                DDLogInfo("🖨️ Fake printer found: \(printer.name)")
                out.yield(printer)
            }
            // A real scan keeps going for a while after the last printer turns up.
            try await Task.sleep(for: delay)
        } catch {
            // Cancelled because the consumer stopped listening; the deferred `finish()` ends the stream.
        }
    }

    func stopDiscovery() {
        discoveryGeneration += 1
    }

    func connect(to device: PrinterDevice) async throws {
        connectedPrinter = nil
        stopStatusCycle()
        emit(.connecting)
        do {
            try await Task.sleep(for: delay)
        } catch {
            emit(.disconnected)
            throw error
        }
        if let failure = pendingConnectFailure {
            pendingConnectFailure = nil
            DDLogError("🖨️ Fake printer connection failed: \(failure.localizedDescription)")
            emit(.disconnected)
            throw failure
        }
        connectedPrinter = device
        emit(.connected(device))
        DDLogInfo("🖨️ Connected to fake printer: \(device.name)")
        startStatusCycle()
    }

    func disconnect() {
        connectedPrinter = nil
        stopStatusCycle()
        emit(.disconnecting)
        emit(.disconnected)
    }

    func printReceipt(text: String) async throws {
        guard connectedPrinter != nil else {
            DDLogError("🖨️ Cannot print: no fake printer connected")
            throw PrinterError.printerNotConnected
        }
        DDLogInfo("🖨️ Fake printer received receipt:\n\(text)")
        try await Task.sleep(for: delay)
        if let failure = pendingPrintFailure {
            pendingPrintFailure = nil
            DDLogError("🖨️ Fake receipt printing failed: \(failure.localizedDescription)")
            // Mirrors `StarPrinterService`, which disconnects before reporting a lost connection.
            if case .connectionLost = failure {
                disconnect()
            }
            throw failure
        }
        DDLogInfo("🖨️ Fake receipt printed")
    }

    private func startStatusCycle() {
        // Overlapping connects can each get here, so the previous cycle is cancelled rather than orphaned.
        statusCycleTask?.cancel()
        updatePrinterStatus(printerStatuses.first)
        guard printerStatuses.count > 1 else {
            return
        }
        statusCycleTask = Task { [weak self, printerStatuses, delay] in
            var index = 0
            // Holds `self` only while reporting each status, so a dropped fake isn't kept alive by its cycle.
            while true {
                do {
                    try await Task.sleep(for: delay * 3)
                } catch {
                    return
                }
                guard let self else { return }
                index = (index + 1) % printerStatuses.count
                await reportCycledStatus(printerStatuses[index])
            }
        }
    }

    private func stopStatusCycle() {
        statusCycleTask?.cancel()
        statusCycleTask = nil
        updatePrinterStatus(nil)
    }

    private func reportCycledStatus(_ status: PrinterStatus) {
        // A disconnect can run between the sleep ending and this call, cancelling the cycle.
        guard !Task.isCancelled else {
            return
        }
        updatePrinterStatus(status)
    }

    private func updatePrinterStatus(_ status: PrinterStatus?) {
        guard status != printerStatus else {
            return
        }
        printerStatus = status
        for continuation in printerStatusObservers.values {
            continuation.yield(status)
        }
    }

    private func emit(_ status: PrinterConnectionStatus) {
        connectionStatus = status
        for continuation in statusObservers.values {
            continuation.yield(status)
        }
    }
}
#endif
