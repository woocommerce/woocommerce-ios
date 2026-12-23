import UIKit
import Yosemite

/// Defines a protocol for card reader transaction alert providers to conform to - defining what
/// alert viewModels such a provider is expected to provide over the course of performind
/// a card present transaction (payment or refund.)
///
@MainActor
protocol CardReaderTransactionAlertsProviding<AlertDetails> {
    associatedtype AlertDetails
    /// A cancellable alert indicating that we are checking the order at the start of a payment flow
    ///
    func validatingOrder(onCancel: @escaping @MainActor @Sendable () -> Void) -> AlertDetails

    /// A cancellable alert indicating we are preparing a reader to collect card details
    ///
    func preparingReader(onCancel: @escaping @MainActor @Sendable () -> Void) -> AlertDetails

    /// A cancellable alert indicating the reader is ready to collect card details
    ///
    func tapOrInsertCard(title: String,
                         amount: String,
                         inputMethods: CardReaderInput,
                         onCancel: @escaping @MainActor @Sendable () -> Void) -> AlertDetails

    /// A cancellable alert indicating the reader card was inserted
    ///
    func cardInserted(title: String,
                      amount: String,
                      onCancel: @escaping @MainActor @Sendable () -> Void) -> AlertDetails

    /// An alert to display a message from a reader
    ///
    func displayReaderMessage(message: CardReaderDisplayMessage) -> AlertDetails

    /// An alert to show that the transaction is being processed
    ///
    func processingTransaction(title: String) -> AlertDetails

    /// An alert to display successful transaction and provide options related to receipts
    ///
    func success(receiptState: CardReaderTransactionAlertReceiptState) -> AlertDetails

    /// An alert to display a retriable and cancellable error
    ///
    func error(error: Error,
               receiptState: CardReaderTransactionFailureAlertReceiptState,
               tryAgain: @escaping @MainActor @Sendable () -> Void,
               dismissCompletion: @escaping @MainActor @Sendable () -> Void) -> AlertDetails

    /// An alert to display a non-retriable and cancellable error
    ///
    func nonRetryableError(error: Error,
                           receiptState: CardReaderTransactionFailureAlertReceiptState,
                           dismissCompletion: @escaping @MainActor @Sendable () -> Void) -> AlertDetails

    /// An alert to notify the merchant that the transaction was cancelled using a button on the reader
    ///
    func cancelledOnReader() -> AlertDetails?

    /// An alert confirming that an app-initiated cancellation completed after native Tap to Pay UI was shown.
    ///
    func paymentCancellationConfirmation(onDismiss: @escaping @MainActor @Sendable () -> Void) -> AlertDetails?
}

extension CardReaderTransactionAlertsProviding {
    func paymentCancellationConfirmation(onDismiss: @escaping @MainActor @Sendable () -> Void) -> AlertDetails? {
        nil
    }
}
