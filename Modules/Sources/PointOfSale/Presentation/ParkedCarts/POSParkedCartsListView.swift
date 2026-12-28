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
    @State private var cartPendingDeletion: POSParkedCart?
    @State private var lastLoadedCarts: [POSParkedCart]?
    @State private var thumbnailImageSources: [Int64: [String?]] = [:]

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

    private func isDeleting(_ cart: POSParkedCart) -> Bool {
        controller?.deletingCartIDs.contains(cart.id) == true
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
        .posQuestionDialog(item: $cartPendingReplacement) { cart in
            replaceDialog(for: cart)
        }
        // A plain question dialog would not redraw when the delete starts, so this view reads the controller itself.
        .posModal(item: $cartPendingDeletion, style: .questionDialog) { cart in
            DeleteDialog(cart: cart,
                         controller: controller,
                         onDelete: { confirmDelete(cart) },
                         onCancel: { cartPendingDeletion = nil })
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
        let deletingCartIDs = controller?.deletingCartIDs ?? []
        let currentDate = now()
        let currencyFormatter = CurrencyFormatter(currencySettings: currencyProvider.currencySettings)
        return List {
            ForEach(carts) { cart in
                ParkedCartRow(imageSources: thumbnailImageSources[cart.id] ?? [nil],
                              title: rowHelper.title(for: cart),
                              total: rowHelper.formattedTotal(for: cart, currencyFormatter: currencyFormatter),
                              itemNames: rowHelper.itemNames(for: cart),
                              countAndAge: rowHelper.countAndAge(for: cart, now: currentDate),
                              isResuming: resumingCartID == cart.id,
                              onResume: { select(cart) },
                              onDelete: { delete(cart) })
                .disabled(isResuming || deletingCartIDs.contains(cart.id))
                .listRowInsets(EdgeInsets(top: metrics.spacing.small,
                                          leading: metrics.padding.medium,
                                          bottom: metrics.spacing.small,
                                          trailing: metrics.padding.medium))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("pos-parked-cart-row")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            await load()
        }
        .task(id: carts.map(\.id)) {
            guard let controller else { return }
            thumbnailImageSources = await controller.thumbnailImageSources(for: carts)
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
        guard !isResuming, !isDeleting(cart) else { return }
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
        guard !isResuming, !isDeleting(cart) else { return }
        message = nil
        cartPendingDeletion = cart
    }

    /// Keeps the dialog open, with progress on its Delete button, until the store confirms the delete.
    func confirmDelete(_ cart: POSParkedCart) {
        guard let controller, !isDeleting(cart) else { return }
        AccessibilityNotification.Announcement(Localization.deleting).post()
        Task { @MainActor in
            defer { cartPendingDeletion = nil }
            do {
                if try await controller.delete(cart) {
                    analytics.track(.pointOfSaleParkedCartDeleted)
                }
            } catch {
                message = .deleteFailed
            }
        }
    }

    func replaceDialog(for cart: POSParkedCart) -> POSQuestionDialog {
        let replaceAction = POSQuestionDialog.Action(title: Localization.replace, action: {
            cartPendingReplacement = nil
            resume(cart)
        })
        guard posModel.canParkCart else {
            return POSQuestionDialog(title: Localization.replaceTitle,
                                     message: Localization.replaceMessage,
                                     primaryAction: replaceAction,
                                     cancelAction: .init(title: Localization.cancel, action: {
                                         cartPendingReplacement = nil
                                     }))
        }
        // The modal's dismiss button cancels, so the second button can offer Replace.
        return POSQuestionDialog(title: Localization.parkFirstTitle,
                                 message: Localization.parkFirstMessage,
                                 primaryAction: .init(title: Localization.parkAndResume, action: {
                                     cartPendingReplacement = nil
                                     resume(cart, parkingCurrentCart: true)
                                 }),
                                 cancelAction: replaceAction)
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
        @ScaledMetric private var scale: CGFloat = 1.0

        let imageSources: [String?]
        let title: String
        let total: String
        let itemNames: String?
        let countAndAge: String
        let isResuming: Bool
        let onResume: () -> Void
        let onDelete: () -> Void

        private var imageDimension: CGFloat {
            min(metrics.cartRowSize * scale, metrics.cartRowSize * Constants.maximumImageSizeMultiplier)
        }

        var body: some View {
            HStack(alignment: .top, spacing: metrics.spacing.none) {
                Button(action: onResume) {
                    HStack(alignment: .top, spacing: metrics.spacing.medium) {
                        POSParkedCartImageGrid(imageSources: imageSources, size: imageDimension)
                        details
                    }
                    .padding(metrics.padding.medium)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.posPlain)
                .accessibilityIdentifier("pos-parked-cart-resume-button")

                deleteButton
                    .padding([.top, .trailing], metrics.padding.small)
            }
            .background(Color.posSurfaceContainerLowest)
            .posItemCardBorderStyles()
        }

        private var details: some View {
            VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
                HStack(alignment: .firstTextBaseline, spacing: metrics.spacing.small) {
                    Text(title)
                        .font(.posBodyLargeBold)
                        .foregroundStyle(Color.posOnSurface)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(total)
                        .font(.posBodyLargeBold)
                        .foregroundStyle(Color.posOnSurface)
                        .fixedSize()
                }
                if let itemNames {
                    Text(itemNames)
                        .font(.posBodyMediumRegular())
                        .foregroundStyle(Color.posOnSurfaceVariantHighest)
                        .lineLimit(2)
                }
                Text(countAndAge)
                    .font(.posBodyMediumRegular())
                    .foregroundStyle(Color.posOnSurfaceVariantHighest)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        }

        private var deleteButton: some View {
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.posButtonSymbolMedium)
                    .foregroundStyle(Color.posOnSurface)
                    .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
                    // With the outer padding, this lines the icon up with the title and gives a larger tap area.
                    .padding(metrics.padding.small)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.posPlain)
            .accessibilityLabel(Localization.delete)
            .accessibilityIdentifier("pos-parked-cart-delete-button")
            // Hidden, not removed, so the row keeps its layout while the spinner shows.
            .opacity(isResuming ? 0 : 1)
            .accessibilityHidden(isResuming)
            .overlay {
                if isResuming {
                    ProgressView()
                        .progressViewStyle(POSProgressViewStyle(size: Constants.spinnerSize, lineWidth: Constants.spinnerLineWidth))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Localization.resuming)
                        .accessibilityIdentifier("pos-parked-cart-resuming-indicator")
                }
            }
        }

        private enum Constants {
            static let maximumImageSizeMultiplier: CGFloat = 1.5
            static let spinnerSize: CGFloat = 20
            static let spinnerLineWidth: CGFloat = 4
        }
    }

    private struct DeleteDialog: View {
        let cart: POSParkedCart
        let controller: POSParkedCartsControllerProtocol?
        let onDelete: () -> Void
        let onCancel: () -> Void

        var body: some View {
            POSQuestionDialogView(dialog: POSQuestionDialog(
                title: Localization.deleteTitle,
                message: Localization.deleteMessage,
                primaryAction: .init(title: Localization.delete,
                                     accessibilityIdentifier: "pos-parked-cart-delete-confirm-button",
                                     action: onDelete),
                cancelAction: .init(title: Localization.deleteCancel, action: onCancel),
                isPrimaryActionLoading: controller?.deletingCartIDs.contains(cart.id) == true
            ))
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
            "pos.savedCarts.list.title",
            value: "Saved carts",
            comment: "Title of the Point of Sale screen that lists the saved carts."
        )
        static let emptyTitle = NSLocalizedString(
            "pos.savedCarts.list.emptyTitle",
            value: "No saved carts",
            comment: "Title shown in the Point of Sale saved carts list when there are no saved carts."
        )
        static let emptySubtitle = NSLocalizedString(
            "pos.savedCarts.list.emptySubtitle",
            value: "Carts you save will appear here.",
            comment: "Subtitle shown in the Point of Sale saved carts list when there are no saved carts."
        )
        static let refresh = NSLocalizedString(
            "pos.savedCarts.list.refreshButton",
            value: "Refresh",
            comment: "Button in the empty Point of Sale saved carts list that loads the list again."
        )
        static let delete = NSLocalizedString(
            "pos.savedCarts.list.deleteAction",
            value: "Delete",
            comment: "Accessibility label of the delete icon on a Point of Sale saved cart row, " +
            "and the button in the dialog that confirms the delete."
        )
        static let deleting = NSLocalizedString(
            "pos.savedCarts.list.deletingAccessibilityLabel",
            value: "Deleting saved cart",
            comment: "VoiceOver announcement when a Point of Sale saved cart starts to be deleted."
        )
        static let resuming = NSLocalizedString(
            "pos.savedCarts.list.resumingAccessibilityLabel",
            value: "Resuming saved cart",
            comment: "VoiceOver label of the spinner on a row of the Point of Sale saved carts list while the cart is resumed."
        )
        static let deleteTitle = NSLocalizedString(
            "pos.savedCarts.deleteDialog.title",
            value: "Delete this saved cart?",
            comment: "Title of the Point of Sale dialog that asks to confirm deleting a saved cart."
        )
        static let deleteMessage = NSLocalizedString(
            "pos.savedCarts.deleteDialog.message",
            value: "You can't resume it after it's deleted.",
            comment: "Message of the Point of Sale dialog that asks to confirm deleting a saved cart."
        )
        static let deleteCancel = NSLocalizedString(
            "pos.savedCarts.deleteDialog.cancelButton",
            value: "Cancel",
            comment: "Button in the Point of Sale delete saved cart dialog that keeps the saved cart."
        )
        static let replaceTitle = NSLocalizedString(
            "pos.savedCarts.replaceDialog.title",
            value: "Replace the current cart?",
            comment: "Title of the Point of Sale dialog that asks to replace the current cart with a saved cart."
        )
        static let replaceMessage = NSLocalizedString(
            "pos.savedCarts.replaceDialog.message",
            value: "The items in the current cart will be removed.",
            comment: "Message of the Point of Sale dialog that asks to replace the current cart with a saved cart."
        )
        static let replace = NSLocalizedString(
            "pos.savedCarts.replaceDialog.replaceButton",
            value: "Replace",
            comment: "Button in the Point of Sale dialog that replaces the current cart with the saved cart."
        )
        static let cancel = NSLocalizedString(
            "pos.savedCarts.replaceDialog.cancelButton",
            value: "Cancel",
            comment: "Button in the Point of Sale replace cart dialog that keeps the current cart."
        )
        static let parkFirstTitle = NSLocalizedString(
            "pos.savedCarts.saveFirstDialog.title",
            value: "Save the current cart first?",
            comment: "Title of the Point of Sale dialog shown when resuming a saved cart while the current cart has items."
        )
        static let parkFirstMessage = NSLocalizedString(
            "pos.savedCarts.saveFirstDialog.message",
            value: "Save it to resume later, or replace it and remove its items.",
            comment: "Message of the Point of Sale dialog shown when resuming a saved cart while the current cart has items."
        )
        static let parkAndResume = NSLocalizedString(
            "pos.savedCarts.saveFirstDialog.saveAndResumeButton",
            value: "Save and resume",
            comment: "Button in the Point of Sale dialog that saves the current cart, then resumes the chosen saved cart."
        )
        static let parkCurrentCartFailed = NSLocalizedString(
            "pos.savedCarts.resume.saveCurrentFailed",
            value: "Couldn't save the current cart. Try again.",
            comment: "Inline message in the Point of Sale saved carts list when saving the current cart before resuming fails."
        )
        static let resumeFailedAfterParking = NSLocalizedString(
            "pos.savedCarts.resume.failedAfterSaving",
            value: "The current cart was saved, but this cart couldn't be resumed. Try again.",
            comment: "Inline message in the Point of Sale saved carts list when the current cart was saved but resuming the chosen cart failed."
        )
        static let resumeNotBuilding = NSLocalizedString(
            "pos.savedCarts.resume.notBuilding",
            value: "Finish or leave checkout before resuming a saved cart.",
            comment: "Inline message in the Point of Sale saved carts list when a cart is tapped during checkout."
        )
        static let alreadyResumed = NSLocalizedString(
            "pos.savedCarts.resume.alreadyResumed",
            value: "This cart was already resumed or removed.",
            comment: "Inline message in the Point of Sale saved carts list when the tapped cart no longer exists."
        )
        static let unsupportedSnapshot = NSLocalizedString(
            "pos.savedCarts.resume.unsupportedSnapshot",
            value: "This cart can't be resumed on this version of the app.",
            comment: "Inline message in the Point of Sale saved carts list when a saved cart was saved in a newer format."
        )
        static let resumeFailed = NSLocalizedString(
            "pos.savedCarts.resume.failed",
            value: "Couldn't resume this cart. Try again.",
            comment: "Inline message in the Point of Sale saved carts list when resuming a cart fails."
        )
        static let deleteFailed = NSLocalizedString(
            "pos.savedCarts.delete.failed",
            value: "Couldn't delete this cart. Try again.",
            comment: "Inline message in the Point of Sale saved carts list when deleting a cart fails."
        )
    }
}

#if DEBUG
private extension POSParkedCartsListView {
    static func preview(_ controller: POSParkedCartsPreviewController) -> some View {
        let model = POSPreviewHelpers.makePreviewAggregateModel(parkedCartsController: controller)
        return POSParkedCartsListView(isPresented: .constant(true), now: { POSParkedCartsPreviewController.previewNow })
            .environment(model)
            .environmentObject(POSFullScreenCoverManager())
    }
}

#Preview("Loaded - iPad") {
    POSParkedCartsListView.preview(POSParkedCartsPreviewController(listState: .loaded(POSParkedCartsPreviewController.sampleCarts)))
}

#Preview("Deleting - iPad") {
    POSParkedCartsListView.preview(POSParkedCartsPreviewController(listState: .loaded(POSParkedCartsPreviewController.sampleCarts), deletingCartIDs: [2]))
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

#Preview("Deleting - iPhone") {
    POSParkedCartsListView.preview(POSParkedCartsPreviewController(listState: .loaded(POSParkedCartsPreviewController.sampleCarts), deletingCartIDs: [2]))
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
