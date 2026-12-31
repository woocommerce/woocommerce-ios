import Foundation
import Observation
import protocol Yosemite.ReceiptPrinterServiceProtocol
import struct Yosemite.PrinterDevice
import enum Yosemite.PrinterConnectionStatus
import enum Yosemite.BluetoothRadioState
import struct Yosemite.PrinterStatus
import enum WooFoundation.BluetoothAuthorization
import protocol WooFoundation.BluetoothAuthorizationProviding
import struct WooFoundation.CoreBluetoothAuthorizationProvider
import struct WooFoundation.WooAnalyticsEvent

/// Where the merchant opened printer setup from, tracked with the setup events.
enum POSPrinterSetupSource: String {
    case settings
    case printReceipt = "print_receipt"
}

/// Owns receipt-printer discovery and the connection lifecycle for POS settings.
///
/// Drives the setup modal through `discoveryState` and the settings status row through
/// `isConnected` / `connectedPrinterName`, wrapping the manufacturer-agnostic
/// `ReceiptPrinterServiceProtocol` so the views never touch the printer service directly.
@MainActor
@Observable
final class POSPrinterConnectionController {
    /// Drives the setup modal: searching → found → connecting, falling back to pairing guidance
    /// when nothing is found, and to what blocks the search when Bluetooth is denied or off.
    private(set) var discoveryState: PrinterDiscoveryState = .idle

    /// Whether a Bluetooth scan is currently running, so the multiple-printers list can show a live
    /// "scanning" indicator while results keep arriving and hide it once the scan window ends.
    private(set) var isDiscovering = false

    /// The printer the merchant connected to, used to label the settings status row.
    private(set) var connectedPrinter: PrinterDevice?

    var connectedPrinterName: String? {
        connectedPrinter?.name
    }

    /// The connected printer's paper, cover and firmware details, `nil` until the printer reports them.
    private(set) var connectedPrinterStatus: PrinterStatus?

    var printerStatus: POSPrinterStatus? {
        connectedPrinterStatus.map(POSPrinterStatus.init)
    }

    var printerFirmwareVersion: String? {
        connectedPrinterStatus?.firmwareVersion
    }

    /// Whether a printer is currently connected, derived from `connectedPrinter`.
    var isConnected: Bool {
        connectedPrinter != nil
    }

    /// The app's current Bluetooth permission, so the setup modal can prompt the merchant to enable
    /// it when it's off. Read live so the flow always reflects the latest permission, including a
    /// grant or denial from the in-app system prompt.
    var bluetoothAuthorization: BluetoothAuthorization {
        bluetoothAuthorizationProvider.current
    }

    private let service: ReceiptPrinterServiceProtocol
    private let analytics: POSAnalyticsProviding
    private let bluetoothAuthorizationProvider: BluetoothAuthorizationProviding
    private let sleep: @MainActor (Duration) async throws -> Void
    private var discoveryTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?
    private var printerStatusTask: Task<Void, Never>?

    /// Printers found since the merchant started this search, excluding duplicates.
    private var discoveredDevices: [PrinterDevice] = []
    /// The setup modal presentation that currently owns the flow. A modal closed and quickly reopened
    /// can run its teardown after the new one starts, so teardown only applies to the current session.
    private var setupSessionID: UUID?
    private var setupSource: POSPrinterSetupSource?

    init(service: ReceiptPrinterServiceProtocol,
         analytics: POSAnalyticsProviding,
         bluetoothAuthorizationProvider: BluetoothAuthorizationProviding = CoreBluetoothAuthorizationProvider(),
         sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.service = service
        self.analytics = analytics
        self.bluetoothAuthorizationProvider = bluetoothAuthorizationProvider
        self.sleep = sleep
        observeConnectionStatus()
        observePrinterStatus()
    }

    isolated deinit {
        discoveryTask?.cancel()
        connectTask?.cancel()
        statusTask?.cancel()
        printerStatusTask?.cancel()
    }

    /// Opens setup with a search, so BLE and already-paired printers connect without the pair-in-Settings
    /// step, which only appears if nothing is found. With Bluetooth permission denied discovery can't run,
    /// so setup stays idle to offer Open Settings. Repeated calls for the same session leave it as is.
    func startSetup(sessionID: UUID, source: POSPrinterSetupSource) {
        guard sessionID != setupSessionID else {
            return
        }
        setupSessionID = sessionID
        setupSource = source
        analytics.track(event: .PointOfSale.receiptPrinterSetupStarted(source: source))
        resetSetup()
        guard bluetoothAuthorization != .denied else {
            return
        }
        startDiscovery()
    }

    /// Starts a fresh Bluetooth discovery, forgetting the printers found before.
    func startDiscovery() {
        discoveredDevices = []
        discoveryState = .searching
        scan()
    }

    /// Lists every printer found so far, so the merchant can connect to any of them while the search
    /// continues. The running scan carries on; a new one starts only if its time window already ended.
    func keepSearching() {
        discoveryState = .foundMultiple(discoveredDevices)
        guard !isDiscovering else {
            return
        }
        scan()
    }

    private func scan() {
        discoveryTask?.cancel()
        isDiscovering = true
        discoveryTask = Task { [weak self, sleep] in
            // Reach the stream through a transient `self` so the in-flight `for await` holds only a
            // weak reference; binding `self` strongly here would retain the controller (which owns
            // this task) and stop its deinit — and this task's cancellation — from running.
            guard let stream = self?.service.discover() else { return }
            // A search that can't run (Bluetooth off) fails at once, so Search again would show the same
            // result with no sign it searched. Runs from the start, so a slower search waits no longer.
            async let minimumSearch: Void? = try? await sleep(Constants.minimumSearchDuration)
            let failure: PrinterDiscoveryState
            do {
                for try await device in stream {
                    // A cancelled discovery (a restart, or the merchant moving on to connecting)
                    // is no longer authoritative and must not overwrite the newer flow's state.
                    guard !Task.isCancelled, let self else { return }
                    handleDiscovered(device)
                }
                guard self?.discoveredDevices.isEmpty == true else {
                    guard !Task.isCancelled else { return }
                    self?.isDiscovering = false
                    return
                }
                failure = .noPrintersFound
            } catch {
                failure = .discoveryFailed
            }
            guard !Task.isCancelled, let bluetoothUpdates = self?.bluetoothUpdatesAfterFailedSearch() else {
                _ = await minimumSearch
                guard !Task.isCancelled, let self else { return }
                isDiscovering = false
                discoveryState = .idle
                return
            }
            for await bluetooth in bluetoothUpdates {
                _ = await minimumSearch
                guard !Task.isCancelled, let self,
                      waitsForBluetooth(afterReporting: bluetooth, failure: failure) else { return }
            }
        }
    }

    /// `nil` when the merchant denied Bluetooth access, which the idle step explains how to turn back on.
    private func bluetoothUpdatesAfterFailedSearch() -> AsyncStream<BluetoothRadioState>? {
        guard bluetoothAuthorization != .denied else {
            return nil
        }
        return service.bluetoothRadioStateUpdates()
    }

    /// Shows why the search found nothing: Bluetooth being off, or else `failure`. Searches again once
    /// Bluetooth is back on. Returns whether it is still waiting for that.
    private func waitsForBluetooth(afterReporting bluetooth: BluetoothRadioState, failure: PrinterDiscoveryState) -> Bool {
        isDiscovering = false
        switch bluetooth {
        case .poweredOff:
            discoveryState = .bluetoothOff
            return true
        case .poweredOn where discoveryState == .bluetoothOff:
            startDiscovery()
            return false
        case .unknown where discoveryState == .bluetoothOff:
            return true
        case .poweredOn, .unknown:
            discoveryState = failure
            return false
        }
    }

    /// Offers the first printer on its own. Later ones wait for Keep Searching instead of replacing that
    /// step, so its buttons don't move away while the merchant is about to tap them.
    private func handleDiscovered(_ device: PrinterDevice) {
        guard !discoveredDevices.contains(where: { $0.id == device.id }) else {
            return
        }
        discoveredDevices.append(device)
        switch discoveryState {
        case .searching:
            discoveryState = .foundOne(device)
        case .foundMultiple:
            discoveryState = .foundMultiple(discoveredDevices)
        case .idle, .noPrintersFound, .foundOne, .connecting, .bluetoothOff, .discoveryFailed, .error:
            break
        }
    }

    /// Connects to the chosen printer, stopping discovery first so the SDK scan is not left running.
    func connect(to device: PrinterDevice) {
        discoveryTask?.cancel()
        connectTask?.cancel()
        isDiscovering = false
        discoveryState = .connecting(device)
        let setupSource = setupSource
        connectTask = Task { [weak self] in
            // Reach the service through a transient `self` so the in-flight connect holds only a weak
            // reference; binding `self` strongly here would retain the controller for the whole
            // (SDK-bounded) connect and stop its deinit — and this task's cancellation — from running.
            guard let service = self?.service else { return }
            await service.stopDiscovery()
            do {
                try await service.connect(to: device)
                // Tracked from this attempt's own result, even once cancelled, so a connect that finishes after
                // the modal closed or reopened is credited to the setup that started it. The modal also closes,
                // cancelling this task, as soon as the printer reports connected.
                self?.analytics.track(event: .PointOfSale.receiptPrinterConnected(source: setupSource))
            } catch {
                // A superseded connect (another printer tapped, or setup cancelled) must not
                // report an error over the newer flow.
                guard !Task.isCancelled, let self else { return }
                discoveryState = .error
            }
        }
    }

    func disconnect() async {
        await service.disconnect()
    }

    /// Tears down the session's in-flight discovery and returns to idle. Ignored once a newer
    /// session has started. Cancelling the discovery task ends its stream, and the service then stops
    /// that scan only, so a late teardown can't end the reopened modal's search.
    func cancelSetup(sessionID: UUID) {
        guard sessionID == setupSessionID else {
            return
        }
        setupSessionID = nil
        setupSource = nil
        resetSetup()
    }

    private func resetSetup() {
        discoveryTask?.cancel()
        connectTask?.cancel()
        isDiscovering = false
        discoveredDevices = []
        discoveryState = .idle
    }

    private func observeConnectionStatus() {
        // Reach the stream through a transient `self` so the long-lived iteration captures only a
        // weak reference. Holding `self` strongly across this never-ending loop would retain the
        // controller (which owns this task) and stop `deinit` — and its cancellation — from running.
        statusTask = Task { [weak self] in
            guard let updates = self?.service.connectionStatusUpdates() else { return }
            for await status in updates {
                guard let self else { return }
                switch status {
                case .connected(let device):
                    connectedPrinter = device
                case .disconnected, .idle:
                    connectedPrinter = nil
                case .connecting, .disconnecting:
                    break
                }
            }
        }
    }

    private func observePrinterStatus() {
        // Weak for the same reason as `observeConnectionStatus()`.
        printerStatusTask = Task { [weak self] in
            guard let updates = self?.service.printerStatusUpdates() else { return }
            for await status in updates {
                guard let self else { return }
                connectedPrinterStatus = status
            }
        }
    }
}

/// The receipt printer status shown in Settings. Which statuses to show is still being designed, so the mapping from
/// the printer's paper and cover state lives only here.
enum POSPrinterStatus: Equatable {
    case ready
    case paperLow
    case paperOut
    case coverOpen

    enum Severity: Equatable {
        case none
        case warning
        case error
    }

    /// Paper low still prints, so it warns; paper out and cover open stop printing.
    var severity: Severity {
        switch self {
        case .ready:
            .none
        case .paperLow:
            .warning
        case .paperOut, .coverOpen:
            .error
        }
    }

    init(_ status: PrinterStatus) {
        if status.isCoverOpen {
            self = .coverOpen
            return
        }
        switch status.paper {
        case .ready:
            self = .ready
        case .nearEmpty:
            self = .paperLow
        case .empty:
            self = .paperOut
        }
    }
}

private extension POSPrinterConnectionController {
    enum Constants {
        static let minimumSearchDuration: Duration = .seconds(1)
    }
}
