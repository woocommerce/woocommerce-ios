import Combine
import Foundation
import Testing
@testable import PointOfSale

/// Run the POS checkout models without opening a screen. A fake store and reader let us vary when replies arrive.
/// For example, going back to the cart before the store replies must not start a payment in the cart.
/// If a rule fails, report the shortest sequence of actions and replies we found that breaks it.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct CheckoutEventOrderTests {
    @Test(arguments: CheckoutScenario.allCases)
    private func test_checkout_when_events_come_in_any_order_then_no_rule_breaks(scenario: CheckoutScenario) async {
        // Given
        let restoreHooks = MainThreadWork.installHooks()
        defer { restoreHooks() }
        let configuration = scenario.world
        var reachedSuccess = false
        var shortest: [CheckoutWorld.State: Int] = [:]
        var failures: [String: [CheckoutEvent]] = [:]
        var branches: [(path: [CheckoutEvent], parent: CheckoutWorld.State?, next: CheckoutEvent?)] = [([], nil, nil)]
        var index = 0

        // When
        // Finish one branch now and replay its siblings later. Keeping models alive
        // between branches lets timers such as Scan to Pay polling change their state.
        while index < branches.count, shortest.count < 100_000 {
            let branch = branches[index]
            index += 1
            if let parent = branch.parent, let length = shortest[parent], length < branch.path.count { continue }
            await MainThreadWork.run { settle in
                let world = CheckoutWorld(scenario: configuration)
                settle()
                defer {
                    world.close()
                    settle()
                }
                var path = branch.path
                for event in path {
                    world.perform(event, settle: settle)
                }
                if let parent = branch.parent, world.state != parent {
                    failures["Replaying the same events changed the checkout state"] = path
                    return
                }

                var next = branch.next
                while true {
                    if let event = next {
                        world.perform(event, settle: settle)
                        path.append(event)
                    }
                    if world.successfulPayment == scenario.paymentMethod {
                        reachedSuccess = true
                    }
                    let broken = world.brokenRules()
                    for rule in broken where path.count < failures[rule]?.count ?? .max {
                        failures[rule] = path
                    }
                    // A shorter route to the same state can shorten any failure after it.
                    let state = world.state
                    guard CheckoutWorld.rulesAboutOutput.isSuperset(of: broken),
                          path.count < shortest[state] ?? .max else { return }
                    shortest[state] = path.count
                    var choices = world.possibleEvents
                    guard let event = choices.popLast() else { return }
                    branches += choices.map { (path, state, $0) }
                    next = event
                }
            }
        }

        // Then
        #expect(index == branches.count)
        #expect(reachedSuccess, "No successful payment by \(scenario.paymentMethod)")
        for (rule, path) in failures.sorted(by: { $0.key < $1.key }) {
            Issue.record("\(rule)\n\(path.map(\.description).joined(separator: "\n"))")
        }
    }
}

private enum CheckoutScenario: CaseIterable {
    case cartAndCard, cardErrors, readerConnection, cash, scanToPay, markAsPaid, lock

    var paymentMethod: PointOfSalePaymentMethod {
        switch self {
        case .cash: .cash
        case .scanToPay: .scanToPay
        case .markAsPaid: .markAsPaid
        default: .card
        }
    }

    /// Bound merchant actions and failures, but always let pending work finish.
    @MainActor var world: CheckoutWorld.Scenario {
        let failures: Set<CheckoutEvent> = [
            .readerConnectionDrops, .readerSearchEnds, .bankDeclines, .bankIsNotReached,
            .orderCheckFails, .chargeAnswerIsLost, .paymentIsNotCreated, .customerCancelsOnReader,
            .storeRejects(.createOrder), .storeRejects(.completeCash), .storeRejects(.completeManually),
            .storeRejects(.makePayable), .storeRejects(.updateScanToPay)
        ]
        let actions: [CheckoutEvent] = [
            .removeRow, .openOrders, .retryOrder, .startCash, .startScanToPay, .startMarkAsPaid,
            .connectReader, .disconnectReader, .retryCard, .leaveCardError, .lock
        ]
        var limits = Dictionary(uniqueKeysWithValues: failures.union(actions).map { ($0, 0) })
        limits[.checkOut] = 2
        limits[.goBackToCart] = 1
        limits[.startNewOrder] = 1
        limits[.addProduct] = self == .readerConnection || self == .lock ? 1 : 2
        let extra: [CheckoutEvent: Int]
        switch self {
        case .cartAndCard:
            extra = [.removeRow: 1, .openOrders: 1, .retryOrder: 1, .storeRejects(.createOrder): 1]
        case .cardErrors:
            extra = [.openOrders: 1, .bankIsNotReached: 1, .orderCheckFails: 1, .chargeAnswerIsLost: 1, .paymentIsNotCreated: 1,
                     .customerCancelsOnReader: 1, .readerConnectionDrops: 1, .retryCard: 2, .leaveCardError: 1]
        case .readerConnection:
            extra = [.connectReader: 2, .disconnectReader: 1, .readerConnectionDrops: 1, .readerSearchEnds: 1, .startCash: 1]
        case .cash:
            extra = [.openOrders: 1, .startCash: 2, .storeRejects(.completeCash): 1]
        case .scanToPay:
            extra = [.startScanToPay: 2, .storeRejects(.makePayable): 1]
        case .markAsPaid:
            extra = [.openOrders: 1, .startMarkAsPaid: 2, .storeRejects(.completeManually): 1]
        case .lock:
            extra = [.lock: 2, .bankDeclines: 1, .retryCard: 1, .leaveCardError: 1]
        }
        return .init(isReaderConnected: self != .readerConnection,
                     limits: limits.merging(extra) { _, value in value },
                     failures: failures,
                     failureLimit: self == .cardErrors ? 2 : .max)
    }
}

extension MockCheckoutReader {
    /// Deliver reader events on the same queue as the real service so the test can wait for subscribers.
    func receiveOnMainThread<P: Publisher>(_ publisher: P) -> AnyPublisher<P.Output, Never> where P.Failure == Never {
        publisher.flatMap { value in
            Future { promise in
                MainThreadWork.add { promise(.success(value)) }
            }
        }.eraseToAnyPublisher()
    }
}

/// Run only this serialized suite's jobs on the main thread. Other tests may need background threads to make progress.
@MainActor
private enum MainThreadWork {
    private typealias Enqueue = @convention(thin) (UnownedJob) -> Void
    private typealias EnqueueHook = @convention(thin) (UnownedJob, Enqueue) -> Void

    private static var isOwnWork = false
    private static var didAddWork = false

    // A main queue block cannot drain its own queue. Start each replay from the run loop instead.
    static func run(_ body: @escaping @MainActor @Sendable (_ settle: () -> Void) -> Void) async {
        await withCheckedContinuation { continuation in
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    asWork(isOwn: true) { body(settle) }
                    continuation.resume()
                }
            }
        }
    }

    /// Like `DispatchQueue.main.async` on the main thread, for a block that starts tasks.
    nonisolated static func add(_ block: @escaping @MainActor @Sendable () -> Void) {
        MainActor.assumeIsolated {
            didAddWork = true
        }
        DispatchQueue.main.async {
            asWork(isOwn: true, block)
        }
    }

    private static func settle() {
        asWork(isOwn: false) {
            var quietRounds = 0
            // A main queue block can add another block, which nothing announces. The second round runs it.
            while quietRounds < 2 {
                didAddWork = false
                var isRoundOver = false
                DispatchQueue.main.async { isRoundOver = true }
                // The run loop can end a turn before it looks at the main queue, so one empty turn does not prove that nothing is ready.
                var emptyTurns = 0
                while !isRoundOver, emptyTurns < 1_000 {
                    emptyTurns += CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource ? 0 : 1
                }
                quietRounds = didAddWork ? 0 : quietRounds + 1
            }
        }
    }

    private static func asWork(isOwn: Bool, _ work: () -> Void) {
        let previous = isOwnWork
        isOwnWork = isOwn
        work()
        isOwnWork = previous
    }

    /// The Swift runtime calls these hooks instead of starting a job on another thread or on the main actor.
    static func installHooks() -> () -> Void {
        let process = dlopen(nil, 0)
        defer { dlclose(process) }
        var installed: [UnsafeMutablePointer<EnqueueHook?>] = []
        for name in ["swift_task_enqueueGlobal_hook", "swift_task_enqueueMainExecutor_hook"] {
            guard let hook = dlsym(process, name)?.assumingMemoryBound(to: EnqueueHook?.self),
                  hook.pointee == nil else { continue }
            installed.append(hook)
            hook.pointee = enqueueOnMain
        }
        return { installed.forEach { $0.pointee = nil } }
    }

    private static let enqueueOnMain: EnqueueHook = { job, enqueue in
        guard Thread.isMainThread, MainActor.assumeIsolated({ isOwnWork }) else {
            return enqueue(job)
        }
        add { job.runSynchronously(on: MainActor.sharedUnownedExecutor) }
    }
}
