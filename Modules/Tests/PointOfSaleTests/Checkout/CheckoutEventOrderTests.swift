import Foundation
import Testing

@MainActor
@Suite(.serialized, .timeLimit(.minutes(5)))
struct CheckoutEventOrderTests {
    @Test(arguments: CheckoutScenario.allCases)
    func test_checkout_when_events_come_in_any_order_then_no_rule_breaks(scenario: CheckoutScenario) async {
        // Given
        let restoreHooks = MainThreadWork.installHooks()
        defer { restoreHooks() }
        let configuration = scenario.world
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
        #expect(shortest.count > 1)
        for (rule, path) in failures.sorted(by: { $0.key < $1.key }) {
            Issue.record("\(rule)\n\(path.map(\.description).joined(separator: "\n"))")
        }
    }
}

enum CheckoutScenario: CaseIterable {
    case cartAndCard, cardErrors, readerConnection, cash, scanToPay, markAsPaid, lock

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
        limits[.addProduct(1)] = self == .readerConnection || self == .lock ? 1 : 2
        limits[.addProduct(2)] = 0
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
