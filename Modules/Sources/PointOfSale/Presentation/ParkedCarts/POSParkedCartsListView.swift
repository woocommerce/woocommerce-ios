import SwiftUI
import struct Yosemite.POSParkedCart
import class WooFoundation.CurrencyFormatter

/// Lists the carts parked on this store, to resume or delete them.
struct POSParkedCartsListView: View {
    @Binding var isPresented: Bool
    /// Called after a parked cart replaced the current cart, just before the list closes.
    private let onResumed: () -> Void
    private let now: () -> Date

    @Environment(PointOfSaleAggregateModel.self) private var posModel
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posAnalytics) private var analytics
    @Environment(\.posCurrencyProvider) private var currencyProvider

    @State private var message: Message?
    @State private var resumingCartID: Int64?
    @State private var cartPendingReplacement: POSParkedCart?
    @State private var lastLoadedCarts: [POSParkedCart]?

    private let rowHelper = POSParkedCartRowViewHelper()

    init(isPresented: Binding<Bool>, now: @escaping () -> Date = Date.init, onResumed: @escaping () -> Void = {}) {
        _isPresented = isPresented
        self.now = now
        self.onResumed = onResumed
    }

    private var controller: POSParkedCartsControllerProtocol? {
        posModel.parkedCartsController
    }

    private var isResuming: Bool {
        resumingCartID != nil || controller?.isResuming == true
    }

    var body: some View {
        VStack(spacing: 0) {
            POSPageHeaderView(
                title: Localization.title,
                backButtonConfiguration: .init(state: isResuming ? .disabled : .enabled,
                                               action: { isPresented = false },
                                               buttonIcon: "xmark",
                                               accessibilityIdentifier: "pos-parked-carts-close-button")
            )
            if let message {
                POSNoticeView<EmptyView>(title: message.text,
                                         icon: Image(systemName: "exclamationmark.triangle"),
                                         style: .alertLowest,
                                         onDismiss: { self.message = nil })
                    .padding(.horizontal, metrics.padding.medium)
                    .padding(.top, metrics.padding.small)
                    .accessibilityIdentifier("pos-parked-carts-message")
            }
            content
        }
        .background(Color.posSurfaceBright.ignoresSafeArea())
        .animation(.default, value: message)
        .task {
            await load()
        }
        .onChange(of: controller?.listState, initial: true) { _, state in
            if case .loaded(let carts) = state {
                lastLoadedCarts = carts
            }
        }
        .posDialog(item: $cartPendingReplacement) { cart in
            replaceDialog(for: cart)
        }
        .accessibilityIdentifier("pos-parked-carts-list")
    }

    @ViewBuilder
    private var content: some View {
        switch controller?.listState ?? .idle {
        case .idle, .loading:
            if let lastLoadedCarts {
                cartsContent(lastLoadedCarts)
            } else {
                ProgressView()
                    .progressViewStyle(POSProgressViewStyle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .loaded(let carts):
            cartsContent(carts)
        case .error:
            POSListErrorView(error: .errorOnLoadingParkedCarts(), onAction: {
                Task { await load() }
            })
        }
    }

    @ViewBuilder
    private func cartsContent(_ carts: [POSParkedCart]) -> some View {
        if carts.isEmpty {
            POSListEmptyView(viewModel: EmptyViewModel()) {
                Task { await load() }
            }
        } else {
            list(carts)
        }
    }

    private func list(_ carts: [POSParkedCart]) -> some View {
        let currentDate = now()
        let currencyFormatter = CurrencyFormatter(currencySettings: currencyProvider.currencySettings)
        return List {
            ForEach(carts) { cart in
                Button {
                    select(cart)
                } label: {
                    ParkedCartRow(title: rowHelper.title(for: cart),
                                  subtitle: rowHelper.subtitle(for: cart, now: currentDate),
                                  total: rowHelper.formattedTotal(for: cart, currencyFormatter: currencyFormatter),
                                  isResuming: resumingCartID == cart.id)
                }
                .buttonStyle(.posPlain)
                .disabled(isResuming)
                .listRowInsets(EdgeInsets(top: metrics.spacing.small,
                                          leading: metrics.padding.medium,
                                          bottom: metrics.spacing.small,
                                          trailing: metrics.padding.medium))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        delete(cart)
                    } label: {
                        Label(Localization.delete, systemImage: "trash")
                    }
                    .tint(Color.posError)
                }
                .accessibilityIdentifier("pos-parked-cart-row")
                .accessibilityAction(named: Localization.delete) {
                    delete(cart)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            await load()
        }
    }
}

// MARK: - Actions

private extension POSParkedCartsListView {
    func load() async {
        await controller?.loadParkedCarts()
    }

    func select(_ cart: POSParkedCart) {
        // A second tap can arrive before the rows redraw as disabled.
        guard !isResuming else { return }
        guard posModel.orderStage == .building else {
            message = .resumeNotBuilding
            return
        }
        message = nil
        if posModel.cart.isNotEmpty {
            cartPendingReplacement = cart
        } else {
            resume(cart)
        }
    }

    func resume(_ cart: POSParkedCart, parkingCurrentCart: Bool = false) {
        // A second tap would fail at once and clear `resumingCartID` while the first resume is still running.
        guard !isResuming else { return }
        resumingCartID = cart.id
        Task { @MainActor in
            defer { resumingCartID = nil }
            do throws(POSParkedCartsError) {
                if parkingCurrentCart {
                    _ = try await posModel.parkCartAndResume(cart)
                } else {
                    _ = try await posModel.resumeParkedCart(cart)
                }
                onResumed()
                isPresented = false
            } catch {
                message = Message(resumeError: error, parkedCurrentCart: parkingCurrentCart)
            }
        }
    }

    func delete(_ cart: POSParkedCart) {
        guard let controller, !isResuming else { return }
        message = nil
        Task { @MainActor in
            do {
                try await controller.delete(cart)
                analytics.track(.pointOfSaleParkedCartDeleted)
            } catch {
                message = .deleteFailed
            }
        }
    }

    func replaceDialog(for cart: POSParkedCart) -> POSDialog {
        let replaceAction = POSDialog.Action(title: Localization.replace, action: {
            cartPendingReplacement = nil
            resume(cart)
        })
        let closeAction = POSDialog.CloseAction(accessibilityLabel: Localization.cancel, action: {
            cartPendingReplacement = nil
        })
        guard posModel.canParkCart else {
            return POSDialog(title: Localization.replaceTitle,
                             message: Localization.replaceMessage,
                             primaryAction: replaceAction,
                             secondaryAction: .init(title: Localization.cancel, action: {
                                 cartPendingReplacement = nil
                             }),
                             closeAction: closeAction)
        }
        return POSDialog(title: Localization.parkFirstTitle,
                         message: Localization.parkFirstMessage,
                         primaryAction: .init(title: Localization.parkAndResume, action: {
                             cartPendingReplacement = nil
                             resume(cart, parkingCurrentCart: true)
                         }),
                         secondaryAction: replaceAction,
                         closeAction: closeAction)
    }
}

// MARK: - Subviews and types

extension POSParkedCartsListView {
    enum Message: Equatable {
        case resumeNotBuilding
        case alreadyResumed
        case unsupportedSnapshot
        case resumeFailed
        case parkCurrentCartFailed
        case resumeFailedAfterParking
        case deleteFailed

        /// `parkedCurrentCart` says whether the current cart was parked first, so a resume failure leaves the cart empty.
        init(resumeError: POSParkedCartsError, parkedCurrentCart: Bool = false) {
            switch resumeError {
            case .alreadyResumed:
                self = .alreadyResumed
            case .unsupportedSnapshot:
                self = .unsupportedSnapshot
            case .parkFailed where parkedCurrentCart:
                self = .parkCurrentCartFailed
            case .parkFailed, .deleteFailed, .resumeFailed:
                self = parkedCurrentCart ? .resumeFailedAfterParking : .resumeFailed
            }
        }

        var text: String {
            switch self {
            case .resumeNotBuilding: Localization.resumeNotBuilding
            case .alreadyResumed: Localization.alreadyResumed
            case .unsupportedSnapshot: Localization.unsupportedSnapshot
            case .resumeFailed: Localization.resumeFailed
            case .parkCurrentCartFailed: Localization.parkCurrentCartFailed
            case .resumeFailedAfterParking: Localization.resumeFailedAfterParking
            case .deleteFailed: Localization.deleteFailed
            }
        }
    }

    private struct ParkedCartRow: View {
        @Environment(\.posMetrics) private var metrics

        let title: String
        let subtitle: String
        let total: String
        let isResuming: Bool

        var body: some View {
            HStack(spacing: metrics.spacing.medium) {
                VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
                    Text(title)
                        .font(.posBodyLargeBold)
                        .foregroundStyle(Color.posOnSurface)
                        .lineLimit(2)
                    Text(subtitle)
                        .font(.posBodyMediumRegular())
                        .foregroundStyle(Color.posOnSurfaceVariantHighest)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isResuming {
                    ProgressView()
                        .progressViewStyle(POSProgressViewStyle(size: metrics.padding.large, lineWidth: metrics.spacing.xSmall))
                } else {
                    Text(total)
                        .font(.posBodyLargeBold)
                        .foregroundStyle(Color.posOnSurface)
                        .monospacedDigit()
                }
            }
            .padding(metrics.padding.medium)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.posSurfaceContainerLowest)
            .posItemCardBorderStyles()
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }

    private struct EmptyViewModel: POSListEmptyViewModelProtocol {
        var title: String { Localization.emptyTitle }
        var subtitle: String { Localization.emptySubtitle }
        var buttonTitle: String? { Localization.refresh }
        var icon: Image { PointOfSaleAssets.noOrders.decorativeImage }
    }
}

private extension POSParkedCartsListView {
    enum Localization {
        static let title = NSLocalizedString(
            "pos.parkedCarts.list.title",
            value: "Parked carts",
            comment: "Title of the Point of Sale screen that lists the parked carts."
        )
        static let emptyTitle = NSLocalizedString(
            "pos.parkedCarts.list.emptyTitle",
            value: "No parked carts",
            comment: "Title shown in the Point of Sale parked carts list when there are no parked carts."
        )
        static let emptySubtitle = NSLocalizedString(
            "pos.parkedCarts.list.emptySubtitle",
            value: "Carts you park will appear here.",
            comment: "Subtitle shown in the Point of Sale parked carts list when there are no parked carts."
        )
        static let refresh = NSLocalizedString(
            "pos.parkedCarts.list.refreshButton",
            value: "Refresh",
            comment: "Button in the empty Point of Sale parked carts list that loads the list again."
        )
        static let delete = NSLocalizedString(
            "pos.parkedCarts.list.deleteAction",
            value: "Delete",
            comment: "Swipe action in the Point of Sale parked carts list that deletes a parked cart."
        )
        static let replaceTitle = NSLocalizedString(
            "pos.parkedCarts.replaceDialog.title",
            value: "Replace the current cart?",
            comment: "Title of the Point of Sale dialog that asks to replace the current cart with a parked cart."
        )
        static let replaceMessage = NSLocalizedString(
            "pos.parkedCarts.replaceDialog.message",
            value: "The items in the current cart will be removed.",
            comment: "Message of the Point of Sale dialog that asks to replace the current cart with a parked cart."
        )
        static let replace = NSLocalizedString(
            "pos.parkedCarts.replaceDialog.replaceButton",
            value: "Replace",
            comment: "Button in the Point of Sale dialog that replaces the current cart with the parked cart."
        )
        static let cancel = NSLocalizedString(
            "pos.parkedCarts.replaceDialog.cancelButton",
            value: "Cancel",
            comment: "Button in the Point of Sale replace cart dialog that keeps the current cart."
        )
        static let parkFirstTitle = NSLocalizedString(
            "pos.parkedCarts.parkFirstDialog.title",
            value: "Park the current cart first?",
            comment: "Title of the Point of Sale dialog shown when resuming a parked cart while the current cart has items."
        )
        static let parkFirstMessage = NSLocalizedString(
            "pos.parkedCarts.parkFirstDialog.message",
            value: "Park it to resume later, or replace it and remove its items.",
            comment: "Message of the Point of Sale dialog shown when resuming a parked cart while the current cart has items."
        )
        static let parkAndResume = NSLocalizedString(
            "pos.parkedCarts.parkFirstDialog.parkAndResumeButton",
            value: "Park and resume",
            comment: "Button in the Point of Sale dialog that parks the current cart, then resumes the chosen parked cart."
        )
        static let parkCurrentCartFailed = NSLocalizedString(
            "pos.parkedCarts.resume.parkCurrentFailed",
            value: "Couldn't park the current cart. Try again.",
            comment: "Inline message in the Point of Sale parked carts list when parking the current cart before resuming fails."
        )
        static let resumeFailedAfterParking = NSLocalizedString(
            "pos.parkedCarts.resume.failedAfterParking",
            value: "The current cart was parked, but this cart couldn't be resumed. Try again.",
            comment: "Inline message in the Point of Sale parked carts list when the current cart was parked but resuming the chosen cart failed."
        )
        static let resumeNotBuilding = NSLocalizedString(
            "pos.parkedCarts.resume.notBuilding",
            value: "Finish or leave checkout before resuming a parked cart.",
            comment: "Inline message in the Point of Sale parked carts list when a cart is tapped during checkout."
        )
        static let alreadyResumed = NSLocalizedString(
            "pos.parkedCarts.resume.alreadyResumed",
            value: "This cart was already resumed or removed.",
            comment: "Inline message in the Point of Sale parked carts list when the tapped cart no longer exists."
        )
        static let unsupportedSnapshot = NSLocalizedString(
            "pos.parkedCarts.resume.unsupportedSnapshot",
            value: "This cart can't be resumed on this version of the app.",
            comment: "Inline message in the Point of Sale parked carts list when a parked cart was saved in a newer format."
        )
        static let resumeFailed = NSLocalizedString(
            "pos.parkedCarts.resume.failed",
            value: "Couldn't resume this cart. Try again.",
            comment: "Inline message in the Point of Sale parked carts list when resuming a cart fails."
        )
        static let deleteFailed = NSLocalizedString(
            "pos.parkedCarts.delete.failed",
            value: "Couldn't delete this cart. Try again.",
            comment: "Inline message in the Point of Sale parked carts list when deleting a cart fails."
        )
    }
}

#if DEBUG
private extension POSParkedCartsListView {
    static func preview(_ controller: POSParkedCartsPreviewController) -> some View {
        let model = POSPreviewHelpers.makePreviewAggregateModel(parkedCartsController: controller)
        return POSParkedCartsListView(isPresented: .constant(true), now: { POSParkedCartsPreviewController.previewNow })
            .environment(model)
    }
}

#Preview("Loaded - iPad") {
    POSParkedCartsListView.preview(POSParkedCartsPreviewController(listState: .loaded(POSParkedCartsPreviewController.sampleCarts)))
}

#Preview("Empty - iPad") {
    POSParkedCartsListView.preview(POSParkedCartsPreviewController(listState: .loaded([])))
}

#Preview("Error - iPad") {
    POSParkedCartsListView.preview(POSParkedCartsPreviewController(listState: .error))
}

#Preview("Loaded - iPhone") {
    POSParkedCartsListView.preview(POSParkedCartsPreviewController(listState: .loaded(POSParkedCartsPreviewController.sampleCarts)))
        .posPreviewSmallestPhone()
}

#Preview("Empty - iPhone") {
    POSParkedCartsListView.preview(POSParkedCartsPreviewController(listState: .loaded([])))
        .posPreviewSmallestPhone()
}

#Preview("Error - iPhone") {
    POSParkedCartsListView.preview(POSParkedCartsPreviewController(listState: .error))
        .posPreviewSmallestPhone()
}
#endif
