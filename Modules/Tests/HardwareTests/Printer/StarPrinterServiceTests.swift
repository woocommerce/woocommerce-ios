import Testing
import Foundation
import StarIO10
@testable import Hardware

@Suite(.timeLimit(.minutes(5)))
struct StarPrinterServiceTests {
    @Test func test_printReceipt_when_no_printer_connected_then_throws_printerNotConnected() async {
        // Given
        let service = StarPrinterService()

        // When / Then
        await #expect(throws: PrinterError.printerNotConnected) {
            try await service.printReceipt(text: "My Store\nOrder #42\nTotal $25.00")
        }
    }

    @Test func test_handleCommunicationError_when_no_printer_connected_then_does_not_report_a_disconnect() async {
        // Given
        let coordinator = StarPrinterCoordinator()
        let (statuses, continuation) = AsyncStream.makeStream(of: PrinterConnectionStatus.self)
        await coordinator.addStatusObserver(id: UUID(), continuation: continuation)

        // When
        await coordinator.handleCommunicationError(StarIO10Error.communication(message: "Communication failed."),
                                                   reportedBy: makeDelegate())
        continuation.finish()

        // Then
        var received: [PrinterConnectionStatus] = []
        for await status in statuses {
            received.append(status)
        }
        #expect(received == [.idle])
    }

    @Test(arguments: [
        StarIO10Error.communication(message: "Communication failed."),
        StarIO10Error.illegalDeviceState(message: "Bluetooth unavailable.", errorCode: .bluetoothUnavailable),
        StarIO10Error.notFound(message: "Printer not found.")
    ])
    func test_isConnectionLoss_when_active_connection_reports_link_error_then_returns_true(error: StarIO10Error) {
        // Given
        let delegate = makeDelegate()

        // When
        let isConnectionLoss = StarPrinterCoordinator.isConnectionLoss(error,
                                                                       reportedBy: delegate,
                                                                       activeDelegate: delegate,
                                                                       isConnecting: false)

        // Then
        #expect(isConnectionLoss)
    }

    @Test func test_isConnectionLoss_when_active_connection_reports_non_link_error_then_returns_false() {
        // Given
        let delegate = makeDelegate()

        // When
        let isConnectionLoss = StarPrinterCoordinator.isConnectionLoss(StarIO10Error.inUse(message: "Printer in use."),
                                                                       reportedBy: delegate,
                                                                       activeDelegate: delegate,
                                                                       isConnecting: false)

        // Then
        #expect(!isConnectionLoss)
    }

    @Test func test_isConnectionLoss_when_reported_by_a_replaced_connection_then_returns_false() {
        // Given
        let replacedDelegate = makeDelegate()
        let activeDelegate = makeDelegate()

        // When
        let isConnectionLoss = StarPrinterCoordinator.isConnectionLoss(StarIO10Error.communication(message: "Communication failed."),
                                                                       reportedBy: replacedDelegate,
                                                                       activeDelegate: activeDelegate,
                                                                       isConnecting: false)

        // Then
        #expect(!isConnectionLoss)
    }

    @Test func test_isConnectionLoss_when_connection_was_already_released_then_returns_false() {
        // When
        let isConnectionLoss = StarPrinterCoordinator.isConnectionLoss(StarIO10Error.communication(message: "Communication failed."),
                                                                       reportedBy: makeDelegate(),
                                                                       activeDelegate: nil,
                                                                       isConnecting: false)

        // Then
        #expect(!isConnectionLoss)
    }

    @Test func test_isConnectionLoss_when_connect_is_in_progress_then_returns_false() {
        // Given
        let delegate = makeDelegate()

        // When
        let isConnectionLoss = StarPrinterCoordinator.isConnectionLoss(StarIO10Error.communication(message: "Communication failed."),
                                                                       reportedBy: delegate,
                                                                       activeDelegate: delegate,
                                                                       isConnecting: true)

        // Then
        #expect(!isConnectionLoss)
    }

    @Test(arguments: [
        (StarPrinterStatusEvent.paper(.nearEmpty), PrinterStatus(paper: .nearEmpty, isCoverOpen: false, firmwareVersion: "1.2")),
        (.paper(.empty), PrinterStatus(paper: .empty, isCoverOpen: false, firmwareVersion: "1.2")),
        (.paper(.ready), PrinterStatus(paper: .ready, isCoverOpen: false, firmwareVersion: "1.2")),
        (.cover(isOpen: true), PrinterStatus(paper: .ready, isCoverOpen: true, firmwareVersion: "1.2")),
        (.cover(isOpen: false), PrinterStatus(paper: .ready, isCoverOpen: false, firmwareVersion: "1.2"))
    ])
    func test_applying_when_printer_reports_an_event_then_updates_only_that_part(event: StarPrinterStatusEvent,
                                                                               expected: PrinterStatus) {
        // Given
        let status = PrinterStatus(paper: .ready, isCoverOpen: false, firmwareVersion: "1.2")

        // When
        let updated = status.applying(event)

        // Then
        #expect(updated == expected)
    }

    @Test func test_connect_when_printer_reports_status_changes_then_streams_them_until_disconnect() async throws {
        try await onCoordinator { coordinator in
            // Given
            let (statuses, continuation) = AsyncStream.makeStream(of: PrinterStatus?.self)
            coordinator.addPrinterStatusObserver(id: UUID(), continuation: continuation)
            var receivedStatuses = statuses.makeAsyncIterator()
            let printer = MockStarPrinterConnection()
            printer.statusToRead = PrinterStatus(paper: .nearEmpty, isCoverOpen: false, firmwareVersion: "1.2")
            let reportingPrinter = StarPrinter(StarConnectionSettings(interfaceType: .bluetooth, identifier: Self.device.id))

            // When
            try await coordinator.connect(to: Self.device, using: printer)
            let beforeConnect = await receivedStatuses.next()
            let onConnect = await receivedStatuses.next()
            let delegate = try #require(printer.printerDelegate as? StarConnectionDelegate)
            delegate.printerIsPaperEmpty(reportingPrinter)
            delegate.printerIsCoverOpen(reportingPrinter)
            let paperEmpty = await receivedStatuses.next()
            let coverOpen = await receivedStatuses.next()
            await coordinator.disconnect()
            let afterDisconnect = await receivedStatuses.next()

            // Then
            #expect(beforeConnect == .some(nil))
            #expect(onConnect == PrinterStatus(paper: .nearEmpty, isCoverOpen: false, firmwareVersion: "1.2"))
            #expect(paperEmpty == PrinterStatus(paper: .empty, isCoverOpen: false, firmwareVersion: "1.2"))
            #expect(coverOpen == PrinterStatus(paper: .empty, isCoverOpen: true, firmwareVersion: "1.2"))
            #expect(afterDisconnect == .some(nil))
        }
    }

    @Test func test_connect_when_reading_the_status_fails_then_reads_it_again_on_the_next_status_change() async throws {
        try await onCoordinator { coordinator in
            // Given
            let (statuses, continuation) = AsyncStream.makeStream(of: PrinterStatus?.self)
            coordinator.addPrinterStatusObserver(id: UUID(), continuation: continuation)
            var receivedStatuses = statuses.makeAsyncIterator()
            let printer = MockStarPrinterConnection()
            printer.readStatusError = StarIO10Error.communication(message: "Communication failed.")
            let (statusRead, statusReadContinuation) = AsyncStream.makeStream(of: Void.self)
            printer.onReadStatus = {
                statusReadContinuation.yield()
            }
            let reportingPrinter = StarPrinter(StarConnectionSettings(interfaceType: .bluetooth, identifier: Self.device.id))
            try await coordinator.connect(to: Self.device, using: printer)
            await firstValue(of: statusRead)

            // When
            printer.readStatusError = nil
            printer.statusToRead = PrinterStatus(paper: .empty, isCoverOpen: true, firmwareVersion: "1.2")
            let delegate = try #require(printer.printerDelegate as? StarConnectionDelegate)
            delegate.printerIsPaperEmpty(reportingPrinter)
            let afterFailedRead = await receivedStatuses.next()
            let afterStatusChange = await receivedStatuses.next()
            await coordinator.disconnect()

            // Then
            #expect(afterFailedRead == .some(nil))
            #expect(afterStatusChange == PrinterStatus(paper: .empty, isCoverOpen: true, firmwareVersion: "1.2"))
        }
    }

    @Test func test_coordinator_when_released_while_a_printer_is_connected_then_deallocates() async throws {
        // Given
        let printer = MockStarPrinterConnection()
        let (statusRead, statusReadContinuation) = AsyncStream.makeStream(of: Void.self)
        printer.onReadStatus = {
            statusReadContinuation.yield()
        }
        var coordinator: StarPrinterCoordinator? = StarPrinterCoordinator()
        weak var releasedCoordinator = coordinator
        try await coordinator?.connect(to: Self.device, using: printer)
        await firstValue(of: statusRead)

        // When
        coordinator = nil

        // Then
        // The monitoring task lets go of the coordinator right after the read, at a point the test can't await directly.
        for _ in 0..<100 where releasedCoordinator != nil {
            await Task.yield()
        }
        #expect(releasedCoordinator == nil)
    }

    @Test func test_connect_when_cancelled_during_open_then_closes_the_late_connection_without_reporting_it() async throws {
        try await onCoordinator { coordinator in
            // Given
            let (statuses, statusContinuation) = observeStatuses(of: coordinator)
            let printer = MockStarPrinterConnection()
            let (opening, releaseOpen) = holdOpen(of: printer)
            let connect = Task {
                try await coordinator.connect(to: Self.device, using: printer)
            }
            await firstValue(of: opening)

            // When
            connect.cancel()
            releaseOpen.finish()

            // Then
            await #expect(throws: CancellationError.self) {
                try await connect.value
            }
            statusContinuation.finish()
            #expect(await collect(statuses) == [.idle, .connecting, .disconnected])
            #expect(printer.closeCallCount == 1)
            #expect(printer.printerDelegate == nil)
            await #expect(throws: PrinterError.printerNotConnected) {
                try await coordinator.printReceipt(text: "Receipt")
            }
        }
    }

    @Test(arguments: [true, false])
    func test_connect_when_retried_while_an_open_is_in_flight_then_waits_and_connects_the_retried_printer(cancelsFirstConnect: Bool) async throws {
        try await onCoordinator { coordinator in
            // Given
            let (statuses, statusContinuation) = observeStatuses(of: coordinator)
            let cancelledPrinter = MockStarPrinterConnection()
            let retriedPrinter = MockStarPrinterConnection()
            let (opening, releaseOpen) = holdOpen(of: cancelledPrinter)
            let cancelledConnect = Task {
                try await coordinator.connect(to: Self.device, using: cancelledPrinter)
            }
            var cancelledPrinterClosesWhenRetryOpened: Int?
            retriedPrinter.onOpen = {
                // As with a real printer, the superseded call finishes while the retried printer is still opening.
                _ = await cancelledConnect.result
                cancelledPrinterClosesWhenRetryOpened = cancelledPrinter.closeCallCount
            }
            await firstValue(of: opening)

            // When
            if cancelsFirstConnect {
                cancelledConnect.cancel()
            }
            let (retryStarted, retryStartedContinuation) = AsyncStream.makeStream(of: Void.self)
            let retry = Task {
                retryStartedContinuation.yield()
                try await coordinator.connect(to: Self.retriedDevice, using: retriedPrinter)
            }
            // Resumes only once the retry suspends, i.e. while it waits for the open that is still held.
            await firstValue(of: retryStarted)
            releaseOpen.finish()

            // Then
            await #expect(throws: CancellationError.self) {
                try await cancelledConnect.value
            }
            try await retry.value
            statusContinuation.finish()
            #expect(await collect(statuses) == [.idle, .connecting, .connecting, .connected(Self.retriedDevice)])
            #expect(cancelledPrinterClosesWhenRetryOpened == 1)
            #expect(cancelledPrinter.closeCallCount == 1)
            #expect(cancelledPrinter.printerDelegate == nil)
            #expect(retriedPrinter.closeCallCount == 0)
        }
    }

    @Test(arguments: [true, false], [true, false])
    func test_connect_when_the_waiting_retry_is_cancelled_then_reports_disconnected(cancelledOpenSucceeds: Bool,
                                                                                     disconnectsWhileWaiting: Bool) async throws {
        try await onCoordinator { coordinator in
            // Given
            let (statuses, statusContinuation) = observeStatuses(of: coordinator)
            let cancelledPrinter = MockStarPrinterConnection()
            if !cancelledOpenSucceeds {
                cancelledPrinter.openError = StarIO10Error.communication(message: "Communication failed.")
            }
            let retriedPrinter = MockStarPrinterConnection()
            let (opening, releaseOpen) = holdOpen(of: cancelledPrinter)
            let cancelledConnect = Task {
                try await coordinator.connect(to: Self.device, using: cancelledPrinter)
            }
            await firstValue(of: opening)
            cancelledConnect.cancel()
            let (retryStarted, retryStartedContinuation) = AsyncStream.makeStream(of: Void.self)
            let retry = Task {
                retryStartedContinuation.yield()
                try await coordinator.connect(to: Self.retriedDevice, using: retriedPrinter)
            }
            await firstValue(of: retryStarted)

            // When
            retry.cancel()
            if disconnectsWhileWaiting {
                await coordinator.disconnect()
            }
            releaseOpen.finish()

            // Then
            _ = await cancelledConnect.result
            await #expect(throws: CancellationError.self) {
                try await retry.value
            }
            statusContinuation.finish()
            let expectedStatuses: [PrinterConnectionStatus] = disconnectsWhileWaiting
                ? [.idle, .connecting, .disconnecting, .disconnected]
                : [.idle, .connecting, .disconnected]
            #expect(await collect(statuses) == expectedStatuses)
            #expect(cancelledPrinter.closeCallCount == (cancelledOpenSucceeds ? 1 : 0))
            #expect(cancelledPrinter.printerDelegate == nil)
            #expect(retriedPrinter.printerDelegate == nil)
        }
    }

    @Test func test_connect_when_called_already_cancelled_then_leaves_the_in_flight_connect_untouched() async throws {
        try await onCoordinator { coordinator in
            // Given
            let (statuses, statusContinuation) = observeStatuses(of: coordinator)
            let printer = MockStarPrinterConnection()
            let latePrinter = MockStarPrinterConnection()
            let (opening, releaseOpen) = holdOpen(of: printer)
            let connect = Task {
                try await coordinator.connect(to: Self.device, using: printer)
            }
            await firstValue(of: opening)

            // When
            let (lateStarted, lateStartedContinuation) = AsyncStream.makeStream(of: Void.self)
            let late = Task {
                lateStartedContinuation.yield()
                try await coordinator.connect(to: Self.retriedDevice, using: latePrinter)
            }
            // Cancelled before it runs, since the test holds the coordinator until it suspends.
            late.cancel()
            await firstValue(of: lateStarted)
            releaseOpen.finish()

            // Then
            try await connect.value
            await #expect(throws: CancellationError.self) {
                try await late.value
            }
            statusContinuation.finish()
            #expect(await collect(statuses) == [.idle, .connecting, .connected(Self.device)])
            #expect(printer.closeCallCount == 0)
            #expect(latePrinter.printerDelegate == nil)
        }
    }
}

private extension StarPrinterServiceTests {
    static let device = PrinterDevice(id: "TSP100IV-1", name: "TSP100IV-1")
    static let retriedDevice = PrinterDevice(id: "TSP100IV-2", name: "TSP100IV-2")

    func makeDelegate() -> StarConnectionDelegate {
        StarConnectionDelegate { _, _ in }
    }

    /// Runs a lifecycle test on a new coordinator, so the mocks and the connect tasks share its isolation. A connect task
    /// calls into the coordinator synchronously, so it holds the actor until its first suspension inside `connect`.
    func onCoordinator(_ test: (isolated StarPrinterCoordinator) async throws -> Void) async throws {
        try await test(StarPrinterCoordinator())
    }

    func observeStatuses(of coordinator: isolated StarPrinterCoordinator)
        -> (AsyncStream<PrinterConnectionStatus>, AsyncStream<PrinterConnectionStatus>.Continuation) {
        let (statuses, continuation) = AsyncStream.makeStream(of: PrinterConnectionStatus.self)
        coordinator.addStatusObserver(id: UUID(), continuation: continuation)
        return (statuses, continuation)
    }

    /// Holds `printer`'s `open()` pending until the returned continuation finishes. The stream emits once it is pending.
    func holdOpen(of printer: MockStarPrinterConnection) -> (opening: AsyncStream<Void>, release: AsyncStream<Void>.Continuation) {
        let (opening, openingContinuation) = AsyncStream.makeStream(of: Void.self)
        let (released, release) = AsyncStream.makeStream(of: Void.self)
        // Iterating the stream in its own task keeps the hold when the test cancels the connect, which would otherwise
        // end the iteration early.
        let gate = Task {
            for await _ in released {}
        }
        printer.onOpen = {
            openingContinuation.yield()
            await gate.value
        }
        return (opening, release)
    }

    func firstValue(of stream: AsyncStream<Void>) async {
        for await _ in stream {
            return
        }
    }

    func collect(_ statuses: AsyncStream<PrinterConnectionStatus>) async -> [PrinterConnectionStatus] {
        var received: [PrinterConnectionStatus] = []
        for await status in statuses {
            received.append(status)
        }
        return received
    }
}
