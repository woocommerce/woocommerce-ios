import Foundation
// StarIO10 predates Swift concurrency, so none of its types are `Sendable`. Every SDK object is owned by the
// `StarPrinterCoordinator` actor below, which is what makes handing them to the SDK's async calls safe.
@preconcurrency import StarIO10

/// Concrete `PrinterDiscoveryService` backed by the Star Micronics StarIO10 SDK.
///
/// Discovers Star printers over Bluetooth and manages the connection lifecycle. The mapping
/// from a discovered `StarPrinter` to its Hardware-domain `PrinterDevice` is kept here,
/// so callers connect by `PrinterDevice` without ever touching StarIO10 types.
///
/// All SDK interaction and mutable state live on the `StarPrinterCoordinator` actor, which
/// serializes access so callbacks and the discovery/connection methods can never race. This
/// type is a thin façade that adapts the actor to the synchronous parts of the protocol.
public final class StarPrinterService: PrinterDiscoveryService {
    private let coordinator = StarPrinterCoordinator()

    public init() {
        // Opt out of StarIO10's diagnostic-info upload, which is enabled by default.
        StarIO10DiagInfoUpload.shared.isEnabled = false
    }

    public func connectionStatusUpdates() -> AsyncStream<PrinterConnectionStatus> {
        AsyncStream { [coordinator] continuation in
            let id = UUID()
            // Register the observer on the actor; it replays the current status immediately, then
            // forwards every change. Registration is async, so it is hopped onto the actor here.
            Task {
                await coordinator.addStatusObserver(id: id, continuation: continuation)
            }
            // Drop the observer when the consumer stops listening, so the actor never yields into a
            // dead continuation.
            continuation.onTermination = { _ in
                Task { await coordinator.removeStatusObserver(id: id) }
            }
        }
    }

    public func printerStatusUpdates() -> AsyncStream<PrinterStatus?> {
        AsyncStream { [coordinator] continuation in
            let id = UUID()
            Task {
                await coordinator.addPrinterStatusObserver(id: id, continuation: continuation)
            }
            continuation.onTermination = { _ in
                Task { await coordinator.removePrinterStatusObserver(id: id) }
            }
        }
    }

    public func bluetoothRadioStateUpdates() -> AsyncStream<BluetoothRadioState> {
        BluetoothRadioStateObserver.updates()
    }

    public func discover() -> AsyncThrowingStream<PrinterDevice, Error> {
        AsyncThrowingStream { [coordinator] continuation in
            let task = Task {
                await coordinator.runDiscovery(emitting: continuation)
            }
            // When the consumer drops or cancels the stream, cancel the discovery task; the
            // coordinator then stops the underlying SDK scan as it unwinds.
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public func stopDiscovery() async {
        await coordinator.stopDiscovery()
    }

    public func connect(to device: PrinterDevice) async throws {
        try await coordinator.connect(to: device)
    }

    public func disconnect() async {
        await coordinator.disconnect()
    }

    public func printReceipt(text: String) async throws {
        try await coordinator.printReceipt(text: text)
    }
}

/// The parts of `StarPrinter` the coordinator drives to connect and print, so the connection lifecycle doesn't depend on
/// the SDK class. `nonisolated(nonsending)` lets the actor call them without sending the printer it owns to another
/// isolation domain.
protocol StarPrinterConnection: AnyObject {
    var printerDelegate: (any PrinterDelegate)? { get set }
    nonisolated(nonsending) func open() async throws
    nonisolated(nonsending) func close() async
    nonisolated(nonsending) func print(command: String) async throws
    /// Reads the paper and cover state, plus the firmware version when the printer reports one.
    nonisolated(nonsending) func readStatus() async throws -> PrinterStatus
}

extension StarPrinter: StarPrinterConnection {
    nonisolated(nonsending) func readStatus() async throws -> PrinterStatus {
        let status = try await getStatus()
        let paper: PrinterStatus.Paper = status.paperEmpty ? .empty : (status.paperNearEmpty ? .nearEmpty : .ready)
        return PrinterStatus(paper: paper,
                             isCoverOpen: status.coverOpen,
                             firmwareVersion: await readFirmwareVersion())
    }

    /// `currentVersion` is only a cached value that can still be empty, so the version is asked of the printer.
    /// A failed read hides the firmware row rather than the paper and cover status.
    nonisolated(nonsending) private func readFirmwareVersion() async -> String? {
        guard let firmware = setting?.firmware else {
            return nil
        }
        do {
            let version = try await firmware.getCurrentVersion()
            return version.isEmpty ? nil : version
        } catch {
            DDLogError("🖨️ Reading printer firmware version failed: \(error.localizedDescription)")
            return nil
        }
    }
}

/// Owns every StarIO10 object and all mutable connection/discovery state.
///
/// Being an actor, it serializes all access on a single executor, so the discovery callbacks (funnelled
/// in via `StarDiscoveryEvent`) and the `connect`/`disconnect`/`stopDiscovery` calls never interleave on
/// shared state. This is what lets the rest of the file stay lock-free.
actor StarPrinterCoordinator {
    /// The in-flight discovery, if any. Compared by identity (`===`) so a superseded discovery that is
    /// still unwinding never mistakes itself for the current one once a newer discovery has replaced it.
    private var activeSession: DiscoverySession?

    /// Maps a discovered device's identifier to its underlying `StarPrinter`,
    /// so we can connect by `PrinterDevice` without exposing StarIO10 types.
    private var discoveredPrinters: [String: StarPrinter] = [:]

    private var printer: (any StarPrinterConnection)? {
        didSet { connectionGeneration += 1 }
    }

    /// Changes on every connect and disconnect, including a reconnect to the same `StarPrinter` instance,
    /// so a print that outlives its connection can't tear down the one that replaced it.
    private var connectionGeneration = 0

    /// Retained for the connected printer's lifetime so the SDK delegate stays alive; released on disconnect.
    /// `StarPrinter` holds `printerDelegate` weakly, so a strong reference here keeps ours from deallocating.
    // swiftlint:disable:next weak_delegate
    private var connectionDelegate: StarConnectionDelegate?

    /// The newest `connect(to:)` attempt. Each attempt waits for the one before it, so we stay the delegate of at most
    /// one printer at a time.
    private var connectTask: Task<Void, any Error>?

    private var isConnecting: Bool {
        connectTask != nil
    }

    /// The latest connection status, replayed to each new observer so it never starts out of sync.
    private var connectionStatus: PrinterConnectionStatus = .idle

    /// One continuation per active `connectionStatusUpdates()` subscriber, keyed so it can be removed
    /// independently when that subscriber stops listening.
    private var statusObservers: [UUID: AsyncStream<PrinterConnectionStatus>.Continuation] = [:]

    /// The connected printer's latest status, replayed to each new observer. `nil` while no printer is connected, or
    /// when its status couldn't be read.
    private var printerStatus: PrinterStatus?

    private var printerStatusObservers: [UUID: AsyncStream<PrinterStatus?>.Continuation] = [:]

    /// Reads the connected printer's status, then applies its status callbacks. Cancelled when the printer disconnects.
    private var statusMonitoringTask: Task<Void, Never>?

    deinit {
        statusMonitoringTask?.cancel()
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

    func runDiscovery(emitting out: AsyncThrowingStream<PrinterDevice, Error>.Continuation) async {
        supersedeActiveSession()

        let session: DiscoverySession
        do {
            let manager = try StarDeviceDiscoveryManagerFactory.create(interfaceTypes: [.bluetooth, .bluetoothLE])
            // The delegate yields each callback into this funnel in the exact order StarIO10 calls it, on its
            // own thread. Draining the funnel below (the single consumer) preserves that order while moving the
            // work onto the actor, so we get Star's synchronous ordering without a lock.
            let (events, eventsContinuation) = AsyncStream.makeStream(of: StarDiscoveryEvent.self)
            let delegate = StarDiscoveryDelegate(continuation: eventsContinuation)
            manager.delegate = delegate
            manager.discoveryTime = Constants.discoveryTimeInMilliseconds

            session = DiscoverySession(manager: manager,
                                       delegate: delegate,
                                       events: eventsContinuation,
                                       out: out)
            activeSession = session

            try manager.startDiscovery()

            for await event in events {
                switch event {
                case .found(let starPrinter):
                    let device = PrinterDevice(id: starPrinter.connectionSettings.identifier,
                                               name: starPrinter.connectionSettings.identifier)
                    discoveredPrinters[device.id] = starPrinter
                    out.yield(device)
                }
            }
        } catch {
            DDLogError("🖨️ Printer discovery failed: \(error.localizedDescription)")
            activeSession = nil
            out.finish(throwing: PrinterError.discoveryFailure)
            return
        }

        // The funnel finished: StarIO10 ended discovery, the consumer cancelled, or a newer discovery
        // superseded this one. Stop the SDK scan and clear the slot only if we are still the active session,
        // so a superseded run leaves the newer one untouched.
        if activeSession === session {
            session.manager.stopDiscovery()
            activeSession = nil
        }
        out.finish()
    }

    func stopDiscovery() {
        activeSession?.manager.stopDiscovery()
    }

    func connect(to device: PrinterDevice) async throws {
        guard let starPrinter = discoveredPrinters[device.id] else {
            DDLogError("🖨️ No discovered printer matches device id \(device.id)")
            throw PrinterError.printerNotFound
        }
        try await connect(to: device, using: starPrinter)
    }

    func connect(to device: PrinterDevice, using starPrinter: any StarPrinterConnection) async throws {
        // An already-cancelled call must not supersede, and so close, a connect that is still in flight.
        try Task.checkCancellation()

        // StarIO10's `open()` ignores task cancellation and has no way to abort it, so a newer call cancels the
        // in-flight attempt and waits for it to settle. That attempt closes a late connection itself.
        let previous = connectTask
        previous?.cancel()
        let attempt = Task {
            _ = await previous?.result
            try Task.checkCancellation()
            try await openConnection(to: device, using: starPrinter)
        }
        connectTask = attempt
        defer {
            // The newest call reports status, so it settles what a failed or cancelled attempt, or a `disconnect()`
            // that deferred to the connect, left in progress.
            if connectTask == attempt {
                connectTask = nil
                if [.connecting, .disconnecting].contains(connectionStatus) {
                    emit(.disconnected)
                }
            }
        }

        try await withTaskCancellationHandler {
            try await attempt.value
        } onCancel: {
            attempt.cancel()
        }
    }

    func disconnect() async {
        let current = printer
        printer = nil
        connectionDelegate = nil
        stopStatusMonitoring()

        emit(.disconnecting)
        current?.printerDelegate = nil
        await current?.close()
        // A `connect(to:)` can start or complete while `close()` is suspended; it reports its own status.
        if printer == nil, !isConnecting {
            emit(.disconnected)
        }
    }

    func printReceipt(text: String) async throws {
        guard let printer else {
            DDLogError("🖨️ Cannot print: no printer connected")
            throw PrinterError.printerNotConnected
        }

        let command = printCommand(text: text)
        let generation = connectionGeneration
        do {
            try await printer.print(command: command)
            DDLogInfo("🖨️ Receipt printed")
        } catch {
            DDLogError("🖨️ Receipt printing failed: \(error.localizedDescription)")
            let printerError = PrinterError(printFailure: error)
            // Without this, `printer` stays set and POS keeps treating the printer as connected, so the
            // next print fails again instead of offering setup.
            if case .connectionLost = printerError, generation == connectionGeneration {
                await disconnect()
            }
            throw printerError
        }
    }

    /// StarIO10 has no disconnect callback: a printer that is turned off, goes out of range, or loses Bluetooth
    /// only shows up as a communication error from the status monitor of the open connection.
    func handleCommunicationError(_ error: any Error, reportedBy delegate: StarConnectionDelegate) async {
        guard Self.isConnectionLoss(error,
                                    reportedBy: delegate,
                                    activeDelegate: connectionDelegate,
                                    isConnecting: isConnecting) else {
            return
        }
        DDLogInfo("🖨️ Printer connection lost")
        await disconnect()
    }

    /// Each connection gets its own delegate, even a reconnect to the same `StarPrinter`, so the delegate identifies
    /// the connection that reported the error. Reports from a replaced connection, repeats after `disconnect()` has
    /// released the delegate, and reports during a `connect(to:)` (which drives its own status) are ignored.
    static func isConnectionLoss(_ error: any Error,
                                 reportedBy delegate: StarConnectionDelegate,
                                 activeDelegate: StarConnectionDelegate?,
                                 isConnecting: Bool) -> Bool {
        guard delegate === activeDelegate, !isConnecting else {
            return false
        }
        if case .connectionLost = PrinterError(printFailure: error) {
            return true
        }
        return false
    }
}

private extension StarPrinterCoordinator {
    enum Constants {
        static let discoveryTimeInMilliseconds = 30000
    }

    /// Runs in a `connect(to:)` attempt's task, which a newer call cancels. Leaves failure status to the newest call.
    func openConnection(to device: PrinterDevice, using starPrinter: any StarPrinterConnection) async throws {
        // Tear down any current connection to a different printer first, so we never leave a second printer
        // open with us still set as its delegate.
        if let existing = printer, existing !== starPrinter {
            await teardown(existing)
        }

        emit(.connecting)
        let delegate = StarConnectionDelegate { [weak self] delegate, error in
            Task { await self?.handleCommunicationError(error, reportedBy: delegate) }
        }
        starPrinter.printerDelegate = delegate
        do {
            try await starPrinter.open()
        } catch {
            starPrinter.printerDelegate = nil
            DDLogError("🖨️ Printer connection failed: \(error.localizedDescription)")
            throw error
        }

        guard !Task.isCancelled else {
            DDLogInfo("🖨️ Closing printer \(device.id) opened by a cancelled or superseded connect")
            starPrinter.printerDelegate = nil
            await starPrinter.close()
            throw CancellationError()
        }
        printer = starPrinter
        connectionDelegate = delegate
        emit(.connected(device))
        DDLogInfo("🖨️ Connected to printer \(device.id)")
        statusMonitoringTask?.cancel()
        statusMonitoringTask = Task { [weak self, events = delegate.statusEvents] in
            // StarIO10 reports paper and cover changes, not the state at connection time, so the status is read first.
            await self?.refreshStatus(reportedBy: delegate)
            // Holds `self` only while applying each event, so a dropped service isn't kept alive by a connected printer.
            for await event in events {
                guard let self else { return }
                await apply(event, reportedBy: delegate)
            }
        }
    }

    func apply(_ event: StarPrinterStatusEvent, reportedBy delegate: StarConnectionDelegate) async {
        guard delegate === connectionDelegate else {
            return
        }
        guard let printerStatus else {
            // The last read failed, and one event alone doesn't say both the paper and the cover state.
            await refreshStatus(reportedBy: delegate)
            return
        }
        updatePrinterStatus(printerStatus.applying(event))
    }

    func refreshStatus(reportedBy delegate: StarConnectionDelegate) async {
        guard let printer, delegate === connectionDelegate else {
            return
        }
        do {
            let status = try await printer.readStatus()
            guard delegate === connectionDelegate, !Task.isCancelled else {
                return
            }
            updatePrinterStatus(status)
        } catch {
            DDLogError("🖨️ Reading printer status failed: \(error.localizedDescription)")
        }
    }

    func stopStatusMonitoring() {
        statusMonitoringTask?.cancel()
        statusMonitoringTask = nil
        updatePrinterStatus(nil)
    }

    func updatePrinterStatus(_ status: PrinterStatus?) {
        guard status != printerStatus else {
            return
        }
        printerStatus = status
        for continuation in printerStatusObservers.values {
            continuation.yield(status)
        }
    }

    /// Records the new status and forwards it to every active observer, so subscribers and the replayed
    /// value the actor hands to new ones stay in lockstep.
    func emit(_ status: PrinterConnectionStatus) {
        connectionStatus = status
        for continuation in statusObservers.values {
            continuation.yield(status)
        }
    }

    /// Closes `existing` and drops it as the active printer, releasing its delegate. Used while switching to a
    /// new printer, so it stays quiet about connection status, which the in-flight `connect(to:)` then drives.
    func teardown(_ existing: any StarPrinterConnection) async {
        existing.printerDelegate = nil
        await existing.close()
        if printer === existing {
            printer = nil
            connectionDelegate = nil
            stopStatusMonitoring()
        }
    }

    /// Ends and stops the in-flight discovery, if any, before a newer one takes its place.
    func supersedeActiveSession() {
        guard let previous = activeSession else {
            return
        }
        activeSession = nil
        // Finish the superseded caller's stream, then end the funnel so its `for await` loop exits, then stop
        // the SDK scan. The loop's own cleanup is a no-op once it sees it is no longer the active session.
        previous.out.finish()
        previous.events.finish()
        previous.manager.stopDiscovery()
    }

    /// Wraps the already-rendered receipt text into a StarXpand print command.
    func printCommand(text: String) -> String {
        let printerBuilder = StarXpandCommand.PrinterBuilder()
            .actionPrintText(text)
            .actionFeedLine(2)
            .actionCut(.partial)
        return StarXpandCommand.StarXpandCommandBuilder()
            .addDocument(StarXpandCommand.DocumentBuilder().addPrinter(printerBuilder))
            .getCommands()
    }
}

/// One callback from StarIO10's discovery delegate, funnelled to the coordinator in call order.
///
/// `StarPrinter` is not `Sendable`; this is the single point where one crosses from the SDK's callback
/// thread to the actor, and it is moved straight into actor-isolated state on arrival.
private enum StarDiscoveryEvent {
    case found(StarPrinter)
}

/// Bundles the state for a single `discover()` call, so a session's manager, delegate, event funnel, and
/// output stream stay together and the session can be compared by identity.
private final class DiscoverySession {
    let manager: any StarDeviceDiscoveryManager
    // `StarDeviceDiscoveryManager` holds its delegate weakly, so the session owns it strongly to keep it alive
    // for the discovery's lifetime; without this, the delegate would deallocate and discovery callbacks would
    // never fire.
    // swiftlint:disable:next weak_delegate
    let delegate: StarDiscoveryDelegate
    let events: AsyncStream<StarDiscoveryEvent>.Continuation
    let out: AsyncThrowingStream<PrinterDevice, Error>.Continuation

    init(manager: any StarDeviceDiscoveryManager,
         delegate: StarDiscoveryDelegate,
         events: AsyncStream<StarDiscoveryEvent>.Continuation,
         out: AsyncThrowingStream<PrinterDevice, Error>.Continuation) {
        self.manager = manager
        self.delegate = delegate
        self.events = events
        self.out = out
    }
}

/// Bridges StarIO10 discovery callbacks into the discovery event funnel, preserving their order.
private final class StarDiscoveryDelegate: NSObject, StarDeviceDiscoveryManagerDelegate {
    private let continuation: AsyncStream<StarDiscoveryEvent>.Continuation

    init(continuation: AsyncStream<StarDiscoveryEvent>.Continuation) {
        self.continuation = continuation
    }

    func manager(_ manager: any StarDeviceDiscoveryManager, didFind printer: StarPrinter) {
        DDLogInfo("🖨️ Found printer \(printer.connectionSettings.identifier)")
        continuation.yield(.found(printer))
    }

    func managerDidFinishDiscovery(_ manager: any StarDeviceDiscoveryManager) {
        DDLogInfo("🖨️ Finished printer discovery")
        continuation.finish()
    }
}

/// A paper or cover change reported by a connected printer's status monitor.
enum StarPrinterStatusEvent: Equatable, Sendable {
    case paper(PrinterStatus.Paper)
    case cover(isOpen: Bool)
}

extension PrinterStatus {
    func applying(_ event: StarPrinterStatusEvent) -> PrinterStatus {
        var status = self
        switch event {
        case .paper(let paper):
            status.paper = paper
        case .cover(let isOpen):
            status.isCoverOpen = isOpen
        }
        return status
    }
}

/// Receives StarIO10 printer-status callbacks for a connected printer. Funnels paper and cover changes into
/// `statusEvents` in call order, and forwards communication errors so the coordinator can detect a dropped connection.
final class StarConnectionDelegate: NSObject, PrinterDelegate {
    let statusEvents: AsyncStream<StarPrinterStatusEvent>
    private let statusEventsContinuation: AsyncStream<StarPrinterStatusEvent>.Continuation
    private let onCommunicationError: @Sendable (StarConnectionDelegate, any Error) -> Void

    init(onCommunicationError: @escaping @Sendable (StarConnectionDelegate, any Error) -> Void) {
        (statusEvents, statusEventsContinuation) = AsyncStream.makeStream()
        self.onCommunicationError = onCommunicationError
    }

    func printer(_ printer: StarPrinter, communicationErrorDidOccur error: any Error) {
        DDLogError("🖨️ Printer communication error: \(error.localizedDescription)")
        onCommunicationError(self, error)
    }

    func printerIsReady(_ printer: StarPrinter) {
        DDLogInfo("🖨️ Printer is ready")
    }

    func printerDidHaveError(_ printer: StarPrinter) {
        DDLogError("🖨️ Printer reported an error")
    }

    func printerIsPaperReady(_ printer: StarPrinter) {
        DDLogInfo("🖨️ Printer paper is ready")
        statusEventsContinuation.yield(.paper(.ready))
    }

    func printerIsPaperNearEmpty(_ printer: StarPrinter) {
        DDLogInfo("🖨️ Printer paper is near empty")
        statusEventsContinuation.yield(.paper(.nearEmpty))
    }

    func printerIsPaperEmpty(_ printer: StarPrinter) {
        DDLogInfo("🖨️ Printer paper is empty")
        statusEventsContinuation.yield(.paper(.empty))
    }

    func printerIsCoverOpen(_ printer: StarPrinter) {
        DDLogInfo("🖨️ Printer cover is open")
        statusEventsContinuation.yield(.cover(isOpen: true))
    }

    func printerIsCoverClose(_ printer: StarPrinter) {
        DDLogInfo("🖨️ Printer cover is closed")
        statusEventsContinuation.yield(.cover(isOpen: false))
    }
}
