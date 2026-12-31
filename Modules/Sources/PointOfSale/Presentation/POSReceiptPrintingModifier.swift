import SwiftUI

extension View {
    /// Runs the Print receipt flow for the success screen inside this view, which starts it with `\.posPrintReceipt`.
    ///
    /// The success screen goes away when the merchant starts a new order, so printer setup and print failures are
    /// presented from here. Apply it inside `posRootModal()`.
    func posReceiptPrinting(router: POSNavigationRouter) -> some View {
        modifier(POSReceiptPrintingModifier(router: router))
    }
}

extension EnvironmentValues {
    @Entry var posPrintReceipt = POSPrintReceiptAction { _ in }
}

struct POSPrintReceiptAction {
    let perform: @MainActor (POSReceiptPrintRequest) -> Void

    @MainActor
    func callAsFunction(_ request: POSReceiptPrintRequest) {
        perform(request)
    }
}

struct POSReceiptPrintRequest: Identifiable, Equatable {
    let id = UUID()
    let receipt: POSPrintableReceipt
    let updateButtonState: @MainActor (POSButtonState) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }
}

private struct POSReceiptPrintingModifier: ViewModifier {
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posAnalytics) private var analytics
    @Environment(\.posAccessSession) private var session
    @EnvironmentObject private var modalManager: POSModalManager
    @EnvironmentObject private var sheetManager: POSSheetManager
    @EnvironmentObject private var coverManager: POSFullScreenCoverManager
    let router: POSNavigationRouter

    @State private var setupRequest: POSReceiptPrintRequest?
    @State private var waitingFailures: [FailedPrint] = []
    @State private var presentedFailure: FailedPrint?
    @State private var selectedFailureAction: (action: POSPrintReceiptFailureAction, request: POSReceiptPrintRequest)?
    @State private var emailRequest: POSReceiptPrintRequest?

    func body(content: Content) -> some View {
        content
            .environment(\.posPrintReceipt, POSPrintReceiptAction(perform: handlePrintReceiptTap))
            .posModal(item: $setupRequest, style: .receiptPrinterSetup) { _ in
                if let controller = posModel.settingsController.printerConnectionController {
                    POSPrinterSetupModal(isPresented: isShowingPrinterSetup, controller: controller, source: .printReceipt)
                }
            }
            .onChange(of: setupRequest) { closedRequest, newRequest in
                // The setup modal auto-dismisses when a printer connects, so the modal closing with a
                // printer connected means setup succeeded — print the receipt the merchant asked for.
                guard let closedRequest, newRequest == nil else { return }
                Task {
                    await coordinator(for: closedRequest).setupModalVisibilityChanged(
                        isPresented: false,
                        isPrinterConnected: posModel.isReceiptPrinterConnected)
                }
            }
            .posDialog(item: $presentedFailure, onDismiss: handleFailureDismissed) { failedPrint in
                .printReceiptFailure(failedPrint.failure,
                                     selectAction: { action in
                                         selectedFailureAction = (action, failedPrint.request)
                                         presentedFailure = nil
                                     },
                                     close: { presentedFailure = nil })
            }
            .onChange(of: session.isLocked) { _, isLocked in
                // Locking closes the failure without `onDismiss`, so a choice made just before would never be handled.
                if isLocked { selectedFailureAction = nil }
            }
            .onChange(of: canPresentWaitingFailure) { _, canPresent in
                guard canPresent else { return }
                presentedFailure = waitingFailures.removeFirst()
            }
            .posFullScreenCover(item: $emailRequest) { request in
                POSSendReceiptView(onDismiss: { emailRequest = nil }) { email in
                    try await posModel.sendReceipt(for: request.receipt, to: email)
                }
                .posHeaderBackButtonIcon(systemName: "xmark")
            }
    }

    private var isShowingPrinterSetup: Binding<Bool> {
        Binding(get: { setupRequest != nil }, set: { if !$0 { setupRequest = nil } })
    }

    /// After New order the merchant can be anywhere in POS. A modal can't show over a sheet or cover, and
    /// `POSModalManager` holds one modal, so a failure waits instead of getting lost or replacing another modal.
    /// It also waits while the merchant types an email address.
    private var canPresentWaitingFailure: Bool {
        !waitingFailures.isEmpty
            && !isHandlingFailureAction
            && !modalManager.isPresented
            && !sheetManager.isPresented
            && !coverManager.isPresented
            && !session.isLocked
            && !isEmailReceiptScreenOpen
    }

    /// Retry can open printer setup and Email receipt a cover, just after the failure closes.
    /// The next failure must not take their place.
    private var isHandlingFailureAction: Bool {
        selectedFailureAction != nil || setupRequest != nil || emailRequest != nil
    }

    private func coordinator(for request: POSReceiptPrintRequest) -> POSPrintReceiptCoordinator {
        POSPrintReceiptCoordinator(analytics: analytics,
                                   refreshReceiptStoreInformation: { await posModel.refreshReceiptStoreInformation() },
                                   printReceipt: { try await posModel.printReceipt(request.receipt) },
                                   presentPrinterSetup: { setupRequest = request },
                                   presentEmailReceipt: { presentEmailReceipt(for: request) },
                                   canPresentFailure: { !isEmailing(request.receipt) },
                                   presentFailure: { waitingFailures.append(FailedPrint(failure: $0, request: request)) },
                                   updateButtonState: request.updateButtonState)
    }

    private func handlePrintReceiptTap(_ request: POSReceiptPrintRequest) {
        Task {
            await coordinator(for: request).printButtonTapped(isPrinterConnected: posModel.isReceiptPrinterConnected)
        }
    }

    /// Acts on the merchant's choice only once the failure modal has closed: `POSModalManager` holds one
    /// modal, so presenting printer setup alongside this dismissal could lose the new modal.
    private func handleFailureDismissed() {
        guard let (action, request) = selectedFailureAction else { return }
        Task {
            // Cleared in the same step that opens printer setup or the email cover, so the next failure can't get in between.
            selectedFailureAction = nil
            await coordinator(for: request).failureActionSelected(action, isPrinterConnected: posModel.isReceiptPrinterConnected)
        }
    }

    /// The navigation path belongs to the current order, so an earlier order's receipt gets its own cover.
    private func presentEmailReceipt(for request: POSReceiptPrintRequest) {
        if posModel.isCurrentOrder(request.receipt) {
            router.pushEmailReceipt()
        } else {
            emailRequest = request
        }
    }

    private func isEmailing(_ receipt: POSPrintableReceipt) -> Bool {
        posModel.isCurrentOrder(receipt) && isEmailReceiptScreenOpen
    }

    private var isEmailReceiptScreenOpen: Bool {
        router.navigationPath.last == .emailReceipt
    }
}

private struct FailedPrint: Identifiable, Equatable {
    let id = UUID()
    let failure: POSPrintReceiptFailure
    let request: POSReceiptPrintRequest
}
