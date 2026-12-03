import Foundation

/// Lets one application password creation run at a time for each site and account, across every `RequestProcessor`.
///
/// Each `AlamofireNetwork` has its own `RequestProcessor`, but they all save the password in the same keychain slot.
/// Without this gate, networks that need a password at the same moment each create one, and some requests then go out
/// with a password the site rejects.
actor ApplicationPasswordCreationGate {
    static let shared = ApplicationPasswordCreationGate()

    private var running: [String: Task<Void, Error>] = [:]

    /// Callers currently waiting for a creation that another caller started. Lets tests wait for a caller to join.
    private(set) var joinedCallers = 0

    /// Runs `create`, or waits for the creation already running for `key`.
    ///
    /// - Returns: whether this call ran `create` (`false` when it joined a running creation), and the creation's result.
    func run(key: String, create: @escaping @Sendable () async throws -> Void) async -> (created: Bool, result: Result<Void, Error>) {
        if let task = running[key] {
            joinedCallers += 1
            let result = await task.result
            joinedCallers -= 1
            return (false, result)
        }
        let task = Task { try await create() }
        running[key] = task
        let result = await task.result
        running[key] = nil
        return (true, result)
    }
}
