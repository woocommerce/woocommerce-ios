import Foundation

/// Run only this serialized suite's jobs on the main thread. Other tests may need background threads to make progress.
@MainActor
enum MainThreadWork {
    private typealias Enqueue = @convention(thin) (UnownedJob) -> Void
    private typealias EnqueueHook = @convention(thin) (UnownedJob, Enqueue) -> Void

    private static var isOwnWork = false
    private static var didAddWork = false

    // A main queue block cannot drain its own queue. Start each replay from the run loop instead.
    static func run(_ body: @escaping @MainActor (_ settle: () -> Void) -> Void) async {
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
    nonisolated static func add(_ block: @escaping @MainActor () -> Void) {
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
