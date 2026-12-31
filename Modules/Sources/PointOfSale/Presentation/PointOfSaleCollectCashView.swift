import SwiftUI
import Combine
import WooFoundation

struct PointOfSaleCollectCashView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posAnalytics) private var analytics
    @Environment(\.floatingControlAreaSize) private var floatingControlAreaSize: CGSize
    @Environment(\.posNavigationRouter) private var router
    @Environment(POSPaymentModel.self) private var paymentModel
    @Environment(\.keyboardObserver) private var keyboardObserver
    @FocusState private var isTextFieldFocused: Bool

    private let viewHelper: CollectCashViewHelper
    private let currencySettings: CurrencySettings
    private let presetAmount: Decimal?

    @Binding private var amountInput: POSCashAmountInputState

    private var textFieldAmountInput: String { amountInput.amount }
    private var isLoading: Bool {
        get { amountInput.isSubmitting }
        nonmutating set { amountInput.isSubmitting = newValue }
    }
    private var errorMessage: String? {
        get { amountInput.errorMessage }
        nonmutating set { amountInput.errorMessage = newValue }
    }
    private var changeDueMessage: String? {
        viewHelper.updatechangeDueMessage(orderTotal: orderTotal, textFieldAmountInput: textFieldAmountInput)
    }

    private let orderTotal: String

    @State private var buttonFrame: CGRect = .zero
    @State private var shouldMinimizePadding: Bool = false

    private var formattedOrderTotal: String {
        String.localizedStringWithFormat(Localization.backNavigationSubtitle, orderTotal)
    }

    private var bottomPadding: CGFloat {
        keyboardObserver.isKeyboardVisible
            ? metrics.padding.medium
            : floatingControlAreaSize.height + metrics.padding.medium
    }

    private var isButtonEnabled: Bool {
        viewHelper.isPaymentButtonEnabled(orderTotal: orderTotal,
                                          textFieldAmountInput: textFieldAmountInput,
                                          isLoading: isLoading)
    }

    init(orderTotal: String, currencySettings: CurrencySettings, amountInput: Binding<POSCashAmountInputState>) {
        self._amountInput = amountInput
        self.viewHelper = CollectCashViewHelper(currencySettings: currencySettings)
        self.currencySettings = currencySettings
        self.presetAmount = viewHelper.parseCurrency(orderTotal)
        self.orderTotal = orderTotal
    }

    var body: some View {
        collectCashContent
            .onChange(of: paymentModel.paymentState.cash) { _, newValue in
                switch newValue {
                case .paymentSuccess:
                    router.popToRoot()
                case .idle:
                    // Card event forced exit from cash (e.g. card tapped during cash flow).
                    router.popToRoot()
                case .collectingCash:
                    break
                }
            }
    }

    private var collectCashContent: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .center, spacing: conditionalPadding(metrics.spacing.medium)) {
                    POSPageHeaderView(title: Localization.backNavigationTitle,
                                      subtitle: formattedOrderTotal,
                                      backButtonConfiguration: .init(state: isLoading ? .disabled: .enabled,
                                                                     action: cancelCashPayment))

                    VStack(alignment: .center, spacing: conditionalPadding(metrics.spacing.medium)) {
                        Spacer()

                        VStack(alignment: .center, spacing: conditionalPadding(metrics.spacing.xSmall)) {
                            POSCashAmountTextField(
                                input: $amountInput,
                                isFocused: $isTextFieldFocused,
                                currencySettings: currencySettings,
                                preset: presetAmount,
                                onSubmit: {
                                    Task { @MainActor in
                                        await submitCashAmount()
                                    }
                                }
                            )

                            if let changeDue = changeDueMessage {
                                Text(changeDue)
                                    .font(.posBodySmallRegular())
                                    .foregroundColor(.posOnSurfaceVariantLowest)
                            }

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.posBodySmallRegular())
                                    .foregroundColor(.posError)
                            }
                        }

                        Spacer()

                        Button(action: {
                            Task { @MainActor in
                                await submitCashAmount()
                            }
                        }, label: {
                            Text(Localization.markPaymentCompletedButtonTitle)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                        })
                        .measureFrame {
                            buttonFrame = $0
                        }
                        .buttonStyle(POSFilledButtonStyle(size: .normal, isLoading: isLoading))
                        .accessibilityIdentifier("pos-mark-payment-complete-button")
                        .frame(maxWidth: .infinity)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .disabled(!isButtonEnabled)
                    }
                    .posPadding(.horizontal, \.medium)
                    .padding(.bottom, bottomPadding)
                }
                .frame(minHeight: geometry.size.height)
                .animation(.easeInOut, value: errorMessage)
                .animation(.easeInOut, value: changeDueMessage != nil)
                .onChange(of: textFieldAmountInput) {
                    errorMessage = nil
                }
                .onReceive(Publishers.keyboardFrame) {
                    shouldMinimizePadding = $0.intersects(buttonFrame)
                }
                .animation(.default, value: shouldMinimizePadding)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea([])
        .posEdgeSwipeBackAction(isEnabled: !isLoading, onBack: cancelCashPayment)
    }

    private func markComplete() async throws {
        let changeDueAmount = viewHelper.formattedChangeDueAmount(orderTotal: orderTotal,
                                                                  textFieldAmountInput: textFieldAmountInput)
        let cashDetails = viewHelper.cashDetails(orderTotal: orderTotal, textFieldAmountInput: textFieldAmountInput)
        try await paymentModel.collectCashPayment(changeDueAmount: changeDueAmount, cashDetails: cashDetails)
    }
}

private extension PointOfSaleCollectCashView {
    private func cancelCashPayment() {
        // Device check, not size class: only on iPhone the navigation pop takes the keyboard along with the screen.
        if UIDevice.current.userInterfaceIdiom != .phone {
            isTextFieldFocused = false
        }
        Task { @MainActor in
            await paymentModel.cancelCashPayment()
            router.popToRoot()
        }
    }

    private func submitCashAmount() async {
        guard !isLoading else { return }
        analytics.track(.pointOfSaleCashPaymentTapped)
        isLoading = true
        do {
            try await markComplete()
        } catch {
            errorMessage = Localization.failedToCollectCashPayment
        }
        isLoading = false
        isTextFieldFocused = false
    }
}

private extension PointOfSaleCollectCashView {
    private func conditionalPadding(_ padding: CGFloat) -> CGFloat {
        if shouldMinimizePadding {
            return metrics.spacing.xSmall
        }

        return padding
    }

    enum Localization {
        static let backNavigationTitle = NSLocalizedString(
            "pointOfSale.cashview.back.navigation.title",
            value: "Cash payment",
            comment: "Title for the cash payment view navigation back button"
        )
        static let backNavigationSubtitle = NSLocalizedString(
            "pointOfSale.cashview.back.navigation.subtitle",
            value: "Total: %1$@",
            comment: "Subtitle for the cash payment view navigation back button" +
            "Reads as 'Total: $1.23'"
        )
        static let markPaymentCompletedButtonTitle = NSLocalizedString(
            "pointOfSale.cashview.button.markpaymentcompleted.title",
            value: "Mark payment as complete",
            comment: "Button to mark a cash payment as completed"
        )
        static let failedToCollectCashPayment = NSLocalizedString(
            "pointOfSale.cashview.failedtocollectcashpayment.errormessage",
            value: "Error trying to process payment. Try again.",
            comment: "Error message when the system fails to collect a cash payment."
        )
    }
}

#if DEBUG
#Preview {
    let model = POSPreviewHelpers.makePreviewAggregateModel()
    PointOfSaleCollectCashView(orderTotal: "$1.23", currencySettings: CurrencySettings(), amountInput: .constant(.init()))
        .environment(model.paymentModel)
}
#endif
