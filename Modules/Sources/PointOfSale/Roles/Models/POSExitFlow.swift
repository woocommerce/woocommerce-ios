import Foundation
import Observation

@Observable
@MainActor
final class POSExitFlow {
    struct Confirmation: Identifiable, Equatable {
        let id = UUID()
        let sessionID: ObjectIdentifier
        let scope: POSPINSessionTokens.Token

        @MainActor
        func belongs(to session: POSAccessSession) -> Bool {
            sessionID == ObjectIdentifier(session) && scope == session.accessScope && !session.isLocked
        }
    }

    private enum Stage {
        case idle
        case confirming(Confirmation, onExit: (() -> Void)?)
        case dismissing(Confirmation, onExit: (() -> Void)?)
        case authorizing(Confirmation)
        case exited
    }

    let approvalHandler = POSManagerOverrideHandler()
    private var stage: Stage = .idle

    var confirmation: Confirmation? {
        guard case .confirming(let request, _) = stage else { return nil }
        return request
    }

    func request(session: POSAccessSession, onExit: (() -> Void)? = nil) {
        guard let request = makeRequest(session: session) else { return }
        stage = .confirming(request, onExit: onExit)
    }

    func requestWithoutConfirmation(session: POSAccessSession, reason: String, onExit: @escaping () -> Void) {
        guard let request = makeRequest(session: session) else { return }
        authorize(request, session: session, reason: reason, onExit: onExit)
    }

    private func makeRequest(session: POSAccessSession) -> Confirmation? {
        guard !session.isLocked else { return nil }
        switch stage {
        case .idle: break
        case .authorizing where approvalHandler.request == nil: break
        case .confirming, .dismissing, .authorizing, .exited: return nil
        }
        approvalHandler.configure(session: session)
        return Confirmation(sessionID: ObjectIdentifier(session), scope: session.accessScope)
    }

    func confirm(_ request: Confirmation) {
        guard case .confirming(let pending, let onExit) = stage, pending == request else { return }
        stage = .dismissing(request, onExit: onExit)
    }

    func cancelConfirmation() {
        guard confirmation != nil else { return }
        stage = .idle
    }

    func confirmationDismissed(_ request: Confirmation,
                               session: POSAccessSession,
                               reason: String,
                               onExit: @escaping () -> Void) {
        guard case .dismissing(let pending, let requestedExit) = stage, pending == request else { return }
        // Wait for the shared dialog's removal before presenting approval in the same modal host.
        authorize(request, session: session, reason: reason, onExit: requestedExit ?? onExit)
    }

    private func authorize(_ request: Confirmation, session: POSAccessSession, reason: String, onExit: @escaping () -> Void) {
        guard request.belongs(to: session) else {
            cancel()
            return
        }
        stage = .authorizing(request)
        approvalHandler.gate(.exitPOS, reason: reason) { _ in
            guard case .authorizing(let pending) = self.stage,
                  pending == request, request.belongs(to: session) else { return }
            self.stage = .exited
            onExit()
        }
    }

    func cancel() {
        stage = .idle
        approvalHandler.cancel()
    }
}
