import SwiftUI
import enum Hardware.HIDBarcodeParserError

struct PointOfSalePaymentSuccessView: View {
    @Environment(\.posMetrics) private var metrics
    let viewModel: PointOfSalePaymentSuccessViewModel
    let customerEmail: String?
    let successAction: PaymentFlowAction
    let onSuccessScreenBarcodeScanned: ((Result<String, HIDBarcodeParserError>) -> Void)?
    @Environment(\.dynamicTypeSize) var dynamicTypeSize

    @State private var isViewLoaded: Bool = false
    @State private var printButtonState: POSButtonState = .idle
    @AccessibilityFocusState private var isTitleFocused: Bool
    @Environment(\.posNavigationRouter) private var router
    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posPrintReceipt) private var printReceipt

    private var isBarcodeScanningEnabled: Bool {
        onSuccessScreenBarcodeScanned != nil && !router.isNavigated
    }

    var body: some View {
        successView
        .frame(maxWidth: .infinity)
        .background(Color.posSurfaceBright)
        .barcodeScanning(enabled: .constant(isBarcodeScanningEnabled)) { barcode in
            onSuccessScreenBarcodeScanned?(barcode)
        }
        .onAppear {
            Task { @MainActor in
                withAnimation(.spring(response: 0.6, dampingFraction: 0.8).delay(0.1)) {
                    isViewLoaded = true
                }
                isTitleFocused = true
            }
        }
        .task(id: printButtonState) {
            guard printButtonState == .success else { return }
            try? await Task.sleep(for: Constants.printConfirmationDuration)
            guard !Task.isCancelled else { return }
            printButtonState = .idle
        }
    }

    private func handlePrintReceiptTap() {
        guard printButtonState == .idle, let receipt = posModel.printableReceipt else { return }
        printReceipt(POSReceiptPrintRequest(receipt: receipt, updateButtonState: { printButtonState = $0 }))
    }

    private var successView: some View {
        POSStatusScreenLayout(buttonsWidth: .capped) {
            VStack(alignment: .center, spacing: metrics.spacing.none) {
                POSSuccessIcon()
                    .renderedIf(!dynamicTypeSize.isAccessibilitySize)
                    .scaleEffect(isViewLoaded ? 1 : 0)
                    .opacity(isViewLoaded ? 1 : 0)

                Spacer().frame(height: metrics.spacing.xLarge)

                VStack(alignment: .center, spacing: metrics.spacing.small) {
                    Text(viewModel.title)
                        .font(.posHeadingBold)
                        .foregroundStyle(Color.posOnSurface)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($isTitleFocused)
                        .accessibilityIdentifier("pos-payment-success-view")
                        .offset(y: isViewLoaded ? 0 : Constants.animationOffset)
                        .opacity(isViewLoaded ? 1 : 0)

                    if let message = viewModel.message {
                        Text(message)
                            .font(.posBodyLargeRegular())
                            .foregroundStyle(Color.posOnSurface)
                            .offset(y: isViewLoaded ? 0 : Constants.animationOffset)
                            .opacity(isViewLoaded ? 1 : 0)
                    }
                }

                if let customerEmail, customerEmail.isNotEmpty {
                    Spacer().frame(height: metrics.spacing.small)

                    Text(String(format: Localization.receiptSentFormat, customerEmail))
                        .font(.posBodyLargeRegular())
                        .foregroundStyle(Color.posOnSurface)
                        .offset(y: isViewLoaded ? 0 : Constants.animationOffset)
                        .opacity(isViewLoaded ? 1 : 0)
                }
            }
        } buttons: {
            PaymentsActionButtons(successAction: successAction,
                                  showsPrintReceipt: posModel.receiptPrinter != nil,
                                  printButtonState: printButtonState,
                                  printReceiptAction: handlePrintReceiptTap)
                .offset(y: isViewLoaded ? 0 : Constants.animationOffset)
                .opacity(isViewLoaded ? 1 : 0)
        }
        .multilineTextAlignment(.center)
    }
}

private extension PointOfSalePaymentSuccessView {
    enum Constants {
        static let animationOffset: CGFloat = 100
        static let printConfirmationDuration: Duration = .seconds(2)
    }

    enum Localization {
        static let receiptSentFormat = NSLocalizedString(
            "pointOfSale.paymentSuccessful.receiptSent",
            value: "A receipt has been sent to %1$@.",
            comment: "Informational message shown on payment success screen when an email receipt is automatically sent. " +
            "%1$@ is a placeholder for the customer's email address."
        )
    }
}

#if DEBUG
#Preview {
    let model = POSPreviewHelpers.makePreviewAggregateModel(
        receiptPrinter: POSReceiptPrinterPreviewService()
    )
    PointOfSalePaymentSuccessView(
        viewModel: PointOfSalePaymentSuccessViewModel(formattedOrderTotal: "$3.00",
                                                      paymentMethod: .card),
        customerEmail: "test@example.com",
        successAction: PaymentFlowAction(title: "New order", action: {}, analyticsEvent: nil),
        onSuccessScreenBarcodeScanned: nil
    )
    .environment(model)
}

#Preview("iPhone SE", traits: .sizeThatFitsLayout) {
    let model = POSPreviewHelpers.makePreviewAggregateModel(
        receiptPrinter: POSReceiptPrinterPreviewService()
    )
    PointOfSalePaymentSuccessView(
        viewModel: PointOfSalePaymentSuccessViewModel(formattedOrderTotal: "$1,234.56",
                                                      paymentMethod: .card),
        customerEmail: "a.long.customer.address@example.com",
        successAction: PaymentFlowAction(title: "New order", action: {}, analyticsEvent: nil),
        onSuccessScreenBarcodeScanned: nil
    )
    .environment(model)
    .posPreviewSmallestPhone()
}
#endif
