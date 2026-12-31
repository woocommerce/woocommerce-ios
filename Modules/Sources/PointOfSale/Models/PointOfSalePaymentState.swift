import Foundation

struct PointOfSalePaymentState: Equatable {
    var card: PointOfSaleCardPaymentState {
        didSet {
            switch card {
            case .paymentError where oldValue == .processingPayment:
                hasUnresolvedCardPayment = true
            case .acceptingCard, .cardPaymentSuccessful, .paymentIntentCreationError:
                hasUnresolvedCardPayment = false
            default:
                break
            }
        }
    }

    // A retry may check an earlier charge or reuse the card before it asks for a new one.
    private(set) var hasUnresolvedCardPayment = false
    var canStopCardPayment: Bool { !hasUnresolvedCardPayment && card.canStopWithoutPayment }

    var cash: PointOfSaleCashPaymentState
    var scanToPay: PointOfSaleScanToPayState
    var markAsPaid: PointOfSaleMarkAsPaidState
    /// Completion of an order with a zero total. No payment method is active during it.
    var freeOrder: PointOfSaleFreeOrderState = .idle

    init(card: PointOfSaleCardPaymentState,
         cash: PointOfSaleCashPaymentState,
         scanToPay: PointOfSaleScanToPayState = .idle,
         markAsPaid: PointOfSaleMarkAsPaidState = .idle) {
        self.card = card
        self.cash = cash
        self.scanToPay = scanToPay
        self.markAsPaid = markAsPaid
    }

    static var idle: PointOfSalePaymentState {
        .init(card: .idle, cash: .idle, scanToPay: .idle, markAsPaid: .idle)
    }

    var activePaymentMethod: PointOfSalePaymentMethod {
        if cash != .idle {
            return .cash
        }
        if scanToPay != .idle {
            return .scanToPay
        }
        if markAsPaid != .idle {
            return .markAsPaid
        }
        return .card
    }

    var shownFullScreen: Bool {
        guard freeOrder != .completed else { return true }
        switch activePaymentMethod {
        case .cash:
            return cash.shownFullScreen
        case .scanToPay:
            return scanToPay.shownFullScreen
        case .markAsPaid:
            return markAsPaid.shownFullScreen
        case .card:
            return card.shownFullScreen
        }
    }

    /// Locks reader connection controls only while the active card flow cannot safely be interrupted.
    var disablesCardReaderConnectionControl: Bool {
        card.disablesCardReaderConnectionControl
    }

    /// Lets reader changes recover card collection only when no alternate payment flow owns the screen.
    var allowsAutomaticCardPaymentStartOnReaderChange: Bool {
        guard cash == .idle, scanToPay == .idle, markAsPaid == .idle, freeOrder == .idle else {
            return false
        }
        return card.allowsAutomaticCardPaymentStartOnReaderChange
    }

    var isSuccess: Bool {
        if case .cardPaymentSuccessful = card { return true }
        if cash == .paymentSuccess { return true }
        if case .paymentSuccess = scanToPay { return true }
        if markAsPaid == .paymentSuccess { return true }
        if freeOrder == .completed { return true }
        return false
    }

    /// Whether secondary payment methods can take over the in-flight card flow without
    /// yanking the rug out of an active reader transaction. Shared between cash, scan-to-pay,
    /// and mark-as-paid so any future secondary method can plug in here.
    var allowsSecondaryPaymentMethod: Bool {
        guard freeOrder == .idle, !hasUnresolvedCardPayment else { return false }
        switch card {
        case .idle, .validatingOrderError, .paymentIntentCreationError, .acceptingCard:
            return true
        case .validatingOrder, .preparingReader, .cardInserted, .processingPayment,
             .paymentError, .cardPaymentSuccessful:
            return false
        }
    }

    var allowsCashPayment: Bool {
        guard scanToPay == .idle, markAsPaid == .idle else { return false }
        return allowsSecondaryPaymentMethod
    }

    var allowsScanToPayPayment: Bool {
        guard cash == .idle, markAsPaid == .idle else { return false }
        return allowsSecondaryPaymentMethod
    }

    var allowsMarkAsPaidPayment: Bool {
        guard cash == .idle, scanToPay == .idle else { return false }
        return allowsSecondaryPaymentMethod
    }

    /// True only while the system is actively processing a payment (reader engaged,
    /// network call in flight, QR being scanned). Success and cash flows aren't suppressed
    /// - the cashier can re-enter their PIN from the lock screen if they need to keep working.
    var isAutoLockSuppressing: Bool {
        if freeOrder == .processing { return true }
        if activePaymentMethod == .card {
            switch card {
            case .validatingOrder, .preparingReader, .acceptingCard,
                 .cardInserted, .processingPayment:
                return true
            case .idle, .validatingOrderError, .paymentIntentCreationError, .paymentError,
                 .cardPaymentSuccessful:
                break
            }
        }
        switch cash {
        case .idle, .collectingCash, .paymentSuccess:
            break
        }
        switch scanToPay {
        case .showingQRCode:
            return true
        case .idle, .paymentSuccess:
            break
        }
        switch markAsPaid {
        case .processing:
            return true
        case .idle, .confirming, .paymentSuccess:
            break
        }
        return false
    }
}

enum PointOfSaleCardPaymentState: Equatable {
    case idle
    case acceptingCard
    case cardInserted
    case validatingOrder
    case validatingOrderError
    case paymentIntentCreationError
    case preparingReader
    case processingPayment
    case paymentError
    case cardPaymentSuccessful
}

enum PointOfSaleCashPaymentState: Equatable {
    case idle
    case collectingCash
    case paymentSuccess
}

/// Stages of the QR-based scan-to-pay flow.
/// `.showingQRCode(verification:)` carries the polling state so the view can render the
/// "waiting / detected / errored" status indicator under the QR without separate state.
enum PointOfSaleScanToPayState: Equatable {
    case idle
    case showingQRCode(verification: ScanToPayVerificationStatus)
    case paymentSuccess
}

/// Polling state of the gateway-side scan-to-pay payment.
enum ScanToPayVerificationStatus: Equatable {
    /// Polling in progress, no payment detected yet.
    case waiting
    /// Last polling cycle errored (e.g. transient network failure). The view keeps the QR
    /// visible while retries continue.
    case error
    /// Backend confirmed the payment; the view briefly shows a confirmation indicator before
    /// the model transitions to `.paymentSuccess`.
    case confirming
}

/// Stages of the manual "mark as paid" flow. The `confirming` and `processing` stages stay
/// inline (alert + spinner over the existing UI); only `paymentSuccess` takes over full-screen.
enum PointOfSaleMarkAsPaidState: Equatable {
    case idle
    /// Confirmation alert is shown to the merchant.
    case confirming
    /// Network call in flight (status update sent, awaiting response).
    case processing
    case paymentSuccess
}

enum PointOfSaleFreeOrderState: Equatable {
    case idle
    case processing
    case completed
}

extension PointOfSaleCardPaymentState {
    @MainActor
    init?(from cardPaymentEvent: CardPresentPaymentEvent,
          using paymentEventPresentationStyleDependencies: PointOfSaleCardPresentPaymentEventPresentationStyle.Dependencies) {
        switch cardPaymentEvent {
        case .idle, .show(.cancelledOnReader):
            self = .idle
        case .show(.validatingOrder):
            self = .validatingOrder
        case .show(.preparingForPayment):
            self = .preparingReader
        case .show(.tapSwipeOrInsertCard), .show(.displayReaderMessage(.retryPrompt)):
            self = .acceptingCard
        case .show(.cardInserted):
            self = .cardInserted
        case .show(.processing),
                .show(.displayReaderMessage):
            self = .processingPayment
        case .show(.paymentError):
            if case let .show(eventDetails) = cardPaymentEvent,
               case let .message(messageType) = PointOfSaleCardPresentPaymentEventPresentationStyle(
                for: eventDetails,
                dependencies: paymentEventPresentationStyleDependencies),
               case .validatingOrderError = messageType {
                self = .validatingOrderError
            } else {
                self = .paymentError
            }
        case .show(.paymentCaptureError):
            self = .paymentError
        case .show(.paymentSuccess):
            self = .cardPaymentSuccessful
        case .show(.paymentIntentCreationError):
            self = .paymentIntentCreationError
        default:
            return nil
        }
    }

    var shownFullScreen: Bool {
        switch self {
        case .processingPayment,
                .paymentError,
                .cardPaymentSuccessful:
            return true
        case .idle,
                .validatingOrder,
                .validatingOrderError,
                .paymentIntentCreationError,
                .preparingReader,
                .acceptingCard,
                .cardInserted:
            return false
        }
    }

    var disablesCardReaderConnectionControl: Bool {
        switch self {
        case .processingPayment:
            return true
        case .idle,
                .validatingOrder,
                .validatingOrderError,
                .paymentIntentCreationError,
                .preparingReader,
                .acceptingCard,
                .cardInserted,
                .paymentError,
                .cardPaymentSuccessful:
            return false
        }
    }

    /// Card states where a reader change can safely kick card collection back into motion.
    var allowsAutomaticCardPaymentStartOnReaderChange: Bool {
        switch self {
        case .idle,
                .validatingOrder,
                .validatingOrderError,
                .paymentIntentCreationError,
                .preparingReader,
                .acceptingCard,
                .cardInserted,
                .paymentError:
            return true
        case .processingPayment,
                .cardPaymentSuccessful:
            return false
        }
    }

    var requiresCashExit: Bool {
        switch self {
        case .cardInserted, .processingPayment, .cardPaymentSuccessful:
            return true
        case .idle, .validatingOrder, .validatingOrderError, .paymentIntentCreationError,
             .preparingReader, .acceptingCard, .paymentError:
            return false
        }
    }

    /// False once a card was read, and after a payment error, because the charge can still have succeeded.
    var canStopWithoutPayment: Bool {
        switch self {
        case .idle, .validatingOrder, .validatingOrderError, .paymentIntentCreationError, .preparingReader, .acceptingCard:
            return true
        case .cardInserted, .processingPayment, .paymentError, .cardPaymentSuccessful:
            return false
        }
    }

    var resetsToIdleOnDisconnect: Bool {
        switch self {
        case .preparingReader, .acceptingCard, .validatingOrder:
            return true
        case .idle, .validatingOrderError, .paymentIntentCreationError,
             .cardInserted, .processingPayment, .paymentError, .cardPaymentSuccessful:
            return false
        }
    }
}

extension PointOfSaleCashPaymentState {
    var shownFullScreen: Bool {
        switch self {
        case .idle:
            return false
        case .collectingCash, .paymentSuccess:
            return true
        }
    }
}

extension PointOfSaleScanToPayState {
    var shownFullScreen: Bool {
        switch self {
        case .idle:
            return false
        case .showingQRCode, .paymentSuccess:
            return true
        }
    }

    /// Convenience: are we currently presenting the QR code, regardless of verification status.
    var isShowingQRCode: Bool {
        if case .showingQRCode = self { return true }
        return false
    }
}

extension PointOfSaleMarkAsPaidState {
    /// Confirmation alert and processing spinner stay inline (modal over the totals view);
    /// only `paymentSuccess` takes over full-screen.
    var shownFullScreen: Bool {
        switch self {
        case .idle, .confirming, .processing:
            return false
        case .paymentSuccess:
            return true
        }
    }
}
