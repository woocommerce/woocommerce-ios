import Foundation
import Synchronization

/// Throttler class
///
/// To throttle a function means to ensure that the function is called at most once in a specified time period (for instance, once every 10 seconds).
/// Throttle function must be called at each change of the state.
/// (eg: in a search box you may want call it on textDidChange)
///
final class Throttler: Sendable {
    private struct State {
        var job: DispatchWorkItem?
        var previousRun = Date.distantPast
    }

    private let queue: DispatchQueue
    private let state = Mutex(State())
    private let maxInterval: Double

    init(seconds: Double, queue: DispatchQueue = .global(qos: .background)) {
        self.maxInterval = seconds
        self.queue = queue
    }

    func throttle(block: @escaping @Sendable () -> Void) {
        state.withLock { state in
            state.job?.cancel()
            let job = DispatchWorkItem { [weak self] in
                self?.state.withLock { $0.previousRun = Date() }
                block()
            }
            state.job = job
            let delay = Date().timeIntervalSince(state.previousRun) > maxInterval ? 0 : maxInterval
            queue.asyncAfter(deadline: .now() + delay, execute: job)
        }
    }

    func cancel() {
        state.withLock { $0.job?.cancel() }
    }
}
