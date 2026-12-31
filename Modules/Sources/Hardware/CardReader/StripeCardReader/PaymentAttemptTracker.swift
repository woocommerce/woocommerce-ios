import Foundation

/// Stripe can finish a canceled payment after the next one starts. Only the active attempt can
/// update the intent and collection command, but an earlier creation callback still needs its cancellation.
final class PaymentAttemptTracker<Intent, Command> {
    struct Attempt {
        let id = UUID()
        var intent: Intent?
        var command: Command?
    }

    private let lock = NSLock()
    private var current: Attempt?
    private var canceledIDs: Set<UUID> = []

    var active: Attempt? {
        lock.withLock { current }
    }

    func begin(with intent: Intent? = nil) -> UUID {
        lock.withLock {
            let attempt = Attempt(intent: intent)
            current = attempt
            return attempt.id
        }
    }

    func cancelActive(matching id: UUID? = nil) -> Attempt? {
        lock.withLock {
            guard let current, id == nil || current.id == id else { return nil }
            canceledIDs.insert(current.id)
            return current
        }
    }

    func isCanceled(_ id: UUID) -> Bool {
        lock.withLock { canceledIDs.contains(id) }
    }

    func setIntent(_ intent: Intent?, for id: UUID) {
        lock.withLock {
            guard current?.id == id else { return }
            current?.intent = intent
        }
    }

    func setCommand(_ command: Command?, for id: UUID) {
        lock.withLock {
            guard current?.id == id else { return }
            current?.command = command
        }
    }

    func finish(_ id: UUID, keepingIntent: Bool = false) {
        lock.withLock {
            canceledIDs.remove(id)
            if current?.id == id && !keepingIntent {
                current = nil
            }
        }
    }
}
