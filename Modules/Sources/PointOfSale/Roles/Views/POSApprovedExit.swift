import SwiftUI

/// The one way out of POS for screens that leave without the dashboard's exit confirmation.
/// Staff without the exit capability need manager approval first.
private struct POSApprovedExitModifier: ViewModifier {
    @State private var approval = POSManagerOverrideHandler()
    @StateObject private var modalManager = POSModalManager()
    @StateObject private var coverManager = POSFullScreenCoverManager()
    @StateObject private var sheetManager = POSSheetManager()
    let onExit: () -> Void

    func body(content: Content) -> some View {
        content
            .environment(\.posRequestExit) {
                approval.gate(.exitPOS, reason: POSManagerOverrideHandler.exitReason) { _ in
                    onExit()
                }
            }
            .posManagerOverrideModal(handler: approval)
            .posRootModal()
            .environmentObject(modalManager)
            .environmentObject(coverManager)
            .environmentObject(sheetManager)
    }
}

extension View {
    func posApprovedExit(onExit: @escaping () -> Void) -> some View {
        modifier(POSApprovedExitModifier(onExit: onExit))
    }
}

extension EnvironmentValues {
    @Entry var posRequestExit: @MainActor () -> Void = {}
}
