import Foundation
import Observation

@Observable
@MainActor
final class POSManagerOverrideHandler {
    enum ApprovalResult: Equatable, Sendable {
        case completed
        case cancelled
    }

    typealias PINOperation = @MainActor (String, @MainActor () -> Void) async throws(POSAuthError) -> Bool

    private struct RequestHandle: Sendable {
        let id: UUID
        let task: Task<ApprovalResult, Never>
    }

    @ObservationIgnored private var session: POSAccessSession?
    @ObservationIgnored private var requestTask: Task<ApprovalResult, Never>?
    @ObservationIgnored private var pinInput: AsyncStream<String>.Continuation?
    @ObservationIgnored private var pendingSubmission: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var latestRequestID: UUID?
    @ObservationIgnored private var didTrackPresentation = false

    private(set) var request: POSManagerOverrideRequest?
    private(set) var pinEntryState: POSPINEntryState = .idle

    init(session: POSAccessSession? = nil) {
        self.session = session
    }

    #if DEBUG
    convenience init(session: POSAccessSession?,
                     initialRequest: POSManagerOverrideRequest? = nil,
                     initialPINEntryState: POSPINEntryState = .idle) {
        self.init(session: session)
        self.request = initialRequest
        self.pinEntryState = initialPINEntryState
    }
    #endif

    func configure(session: POSAccessSession) {
        if let previous = self.session, previous !== session {
            cancel()
        }
        self.session = session
        if let request, pinEntryState == .idle || pinEntryState == .unavailable {
            pinEntryState = .checkingLockout
            Task { await refreshLockoutState(for: request.id) }
        }
    }

    func requestApproval(for capability: POSCapability,
                         title: String = POSManagerOverrideRequest.Localization.approvalRequired,
                         reason: String,
                         operation: PINOperation? = nil) async -> ApprovalResult {
        guard !Task.isCancelled else { return .cancelled }
        let handle = startRequest(for: capability, title: title, reason: reason, operation: operation)
        let result = await withTaskCancellationHandler {
            await handle.task.value
        } onCancel: {
            handle.task.cancel()
        }
        guard latestRequestID == handle.id, !Task.isCancelled else { return .cancelled }
        return result
    }

    /// Runs immediately when the session grants the capability; otherwise waits for one approval, which
    /// authorizes only this call. `approved` tells callers whether this call required
    /// manager approval.
    func gate(_ capability: POSCapability, reason: String, perform: @escaping (_ approved: Bool) -> Void) {
        guard let session else { return }
        if session.allows(capability) {
            perform(false)
        } else {
            let scope = session.accessScope
            // Publish before returning so an immediate cancel cannot miss a queued presentation.
            _ = startRequest(for: capability, reason: reason, onSuccess: {
                // A lock or protection change since the request means it no longer belongs to this operator.
                guard self.session === session, session.accessScope == scope, !session.isLocked else { return }
                perform(true)
            })
        }
    }

    @discardableResult
    func submit(pin: String) async -> Bool {
        guard pendingSubmission == nil else { return false }
        guard let request, let task = requestTask, let pinInput else {
            pinEntryState = .error(kind: .generic)
            return false
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard self.request?.id == request.id, !task.isCancelled, !Task.isCancelled else {
                    continuation.resume(returning: true)
                    return
                }
                pendingSubmission = continuation
                pinEntryState = .loading
                pinInput.yield(pin)
            }
        } onCancel: {
            task.cancel()
        }
    }

    func cancel() {
        requestTask?.cancel()
        latestRequestID = nil
        dismiss()
    }

    func pinEntryState(for requestID: UUID) -> POSPINEntryState {
        request?.id == requestID ? pinEntryState : .checkingLockout
    }

    func requestPresented(_ requestID: UUID) {
        guard let request, request.id == requestID, !didTrackPresentation, !Task.isCancelled,
              let session, !session.isLocked else { return }
        didTrackPresentation = true
        session.rolesAnalytics.trackApprovalRequested(request)
    }

    func refreshWait() async {
        guard let request else { return }
        switch pinEntryState {
        case .waiting, .unavailable: await refreshLockoutState(for: request.id)
        case .idle, .checkingLockout, .loading, .error: break
        }
    }

    func observeWait() async {
        guard let request else { return }
        while self.request?.id == request.id, !Task.isCancelled {
            let interval: Duration = pinEntryState == .unavailable ? .seconds(5) : .seconds(1)
            do { try await Task.sleep(for: interval) } catch { return }
            guard self.request?.id == request.id, !Task.isCancelled else { return }
            await refreshWait()
        }
    }
}

private extension POSManagerOverrideHandler {
    private func startRequest(for capability: POSCapability,
                      title: String = POSManagerOverrideRequest.Localization.approvalRequired,
                      reason: String,
                      operation: PINOperation? = nil,
                      onSuccess: (() -> Void)? = nil) -> RequestHandle {
        cancel()
        let requestingSession = session
        let scope = requestingSession?.accessScope
        let request = POSManagerOverrideRequest(capability: capability, title: title, reason: reason,
                                                requester: requestingSession?.currentStaff,
                                                accessControlMode: requestingSession?.accessControlMode)
        latestRequestID = request.id
        self.request = request
        pinEntryState = .checkingLockout
        let (pins, input) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingOldest(1))
        pinInput = input
        let submitPIN: PINOperation
        if let operation {
            submitPIN = operation
        } else {
            submitPIN = { pin, onPINAccepted throws(POSAuthError) in
                guard let session = self.session else { throw .unknown }
                try await session.requestManagerApproval(withPIN: pin, for: capability)
                onPINAccepted()
                return true
            }
        }
        let task = Task {
            defer {
                if self.request?.id == request.id { dismiss() }
            }
            await refreshLockoutState(for: request.id)
            var didTrackGrant = false
            let currentRequestingSession = { () -> POSAccessSession? in
                guard self.request?.id == request.id, !Task.isCancelled, let requestingSession,
                      self.session === requestingSession, let scope, requestingSession.isCurrent(scope) else { return nil }
                return requestingSession
            }
            for await pin in pins {
                guard self.request?.id == request.id, !Task.isCancelled else { return ApprovalResult.cancelled }
                var didAcceptPIN = false
                do {
                    let succeeded = try await submitPIN(pin) {
                        didAcceptPIN = true
                        guard !didTrackGrant, let session = currentRequestingSession() else { return }
                        didTrackGrant = true
                        session.rolesAnalytics.trackApprovalGranted(request)
                    }
                    guard self.request?.id == request.id, !Task.isCancelled else { return .cancelled }
                    if succeeded {
                        dismiss()
                        // Keep legacy effects contiguous with the session's final ownership check.
                        onSuccess?()
                        return .completed
                    }
                    pinEntryState = .error(kind: .generic)
                } catch {
                    guard self.request?.id == request.id, !Task.isCancelled else { return .cancelled }
                    let error = (error as? POSAuthError) ?? .unknown
                    // Failures after the PIN was accepted belong to the protected operation, not the approval.
                    if !didAcceptPIN, let session = currentRequestingSession(), session.isCurrentPINSession {
                        session.rolesAnalytics.trackApprovalFailure(request, error: error)
                    }
                    pinEntryState = state(for: error)
                }
                resolveSubmission(false)
            }
            return .cancelled
        }
        requestTask = task
        return RequestHandle(id: request.id, task: task)
    }

    func resolveSubmission(_ result: Bool) {
        let continuation = pendingSubmission
        pendingSubmission = nil
        continuation?.resume(returning: result)
    }

    func dismiss() {
        pinInput?.finish()
        pinInput = nil
        requestTask = nil
        request = nil
        didTrackPresentation = false
        pinEntryState = .idle
        // Cancellation is not a rejected PIN and must not trigger keypad failure feedback.
        resolveSubmission(true)
    }

    func refreshLockoutState(for requestID: UUID) async {
        guard request?.id == requestID, pendingSubmission == nil, !Task.isCancelled else { return }
        guard let session else {
            pinEntryState = .unavailable
            return
        }
        do {
            try await session.checkLockoutState()
            guard request?.id == requestID, pendingSubmission == nil, !Task.isCancelled else { return }
            pinEntryState = .idle
        } catch {
            guard request?.id == requestID, pendingSubmission == nil, !Task.isCancelled else { return }
            pinEntryState = state(for: error)
        }
    }

    func state(for error: POSAuthError) -> POSPINEntryState {
        switch error {
        case .invalidPIN: .error(kind: .invalidPIN)
        case .rateLimited(let seconds): .waiting(remainingSeconds: seconds)
        case .unknown: .unavailable
        }
    }
}

extension POSManagerOverrideHandler {
    static let exitReason = NSLocalizedString(
        "pointOfSaleDashboard.exit.approvalDescription",
        value: "Enter the Admin PIN to exit Point of Sale.",
        comment: "Message shown in the manager-override PIN prompt when a staff member without the "
            + "exit permission tries to leave Point of Sale."
    )
}
