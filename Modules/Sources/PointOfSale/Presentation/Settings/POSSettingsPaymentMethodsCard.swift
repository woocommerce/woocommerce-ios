import SwiftUI

/// The switch for each payment method. Every method except card payments also has a handle to change its position.
struct POSSettingsPaymentMethodsCard: View {
    @Environment(\.posMetrics) private var metrics
    let viewModel: POSSettingsPaymentsViewModel
    let approvalHandler: POSManagerOverrideHandler

    /// Resets when the drag ends or the system cancels it.
    @GestureState private var drag: Drag?
    @State private var rowHeights: [POSNonCardPaymentMethod: CGFloat] = [:]

    private struct Drag: Equatable {
        let method: POSNonCardPaymentMethod
        let translation: CGFloat
    }

    private var order: [POSNonCardPaymentMethod] { viewModel.methods.nonCardMethodOrder }

    var body: some View {
        POSInformationCard {
            VStack(alignment: .leading, spacing: rowSpacing) {
                Text(Localization.title)
                    .font(.posBodyLargeBold)
                    .accessibilityAddTraits(.isHeader)

                toggleRow(.card, title: Localization.cardTitle, subtitle: Localization.cardSubtitle)
                    .padding(.leading, Constants.handleWidth + metrics.spacing.small)

                POSDivider()

                ForEach(order, id: \.self) { method in
                    row(for: method)
                }

                if viewModel.didFailToSaveMethods {
                    Text(Localization.saveError)
                        .font(.posBodySmallRegular())
                        .foregroundStyle(Color.posError)
                }
            }
            .animation(.default, value: order)
        }
    }
}

private extension POSSettingsPaymentMethodsCard {
    var rowSpacing: CGFloat { metrics.spacing.medium }

    func row(for method: POSNonCardPaymentMethod) -> some View {
        HStack(spacing: metrics.spacing.small) {
            handle(for: method)
            toggleRow(.nonCard(method), title: method.settingsTitle, subtitle: method.settingsSubtitle)
        }
        .background(Color.posSurfaceContainerLowest)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { rowHeights[method] = $0 }
        .offset(y: offset(for: method))
        .zIndex(drag?.method == method ? 1 : 0)
        .animation(drag?.method == method ? nil : .default, value: offset(for: method))
    }

    func toggleRow(_ method: POSPaymentMethodSetting, title: String, subtitle: String) -> some View {
        POSInformationCardFieldRowWithToggle(
            label: title,
            value: subtitle,
            showSeparator: false,
            isOn: Binding(
                get: { viewModel.methods.isEnabled(method) },
                set: { viewModel.setMethod(method, isEnabled: $0, approvalHandler: approvalHandler) }
            )
        )
    }

    func handle(for method: POSNonCardPaymentMethod) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.posBodyMediumRegular())
            .foregroundStyle(.secondary)
            .frame(width: Constants.handleWidth, height: Constants.handleHeight)
            .contentShape(Rectangle())
            // Global coordinates, because the row moves with the drag.
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($drag) { value, state, _ in
                    state = Drag(method: method, translation: value.translation.height)
                }
                .onEnded { value in
                    move(method, to: targetIndex(of: method, translation: value.translation.height))
                })
            .accessibilityElement()
            .accessibilityLabel(String.localizedStringWithFormat(Localization.handleLabelFormat, method.settingsTitle))
            .accessibilityActions {
                if let index = order.firstIndex(of: method) {
                    if index > 0 {
                        Button(Localization.moveUp) { move(method, to: index - 1) }
                    }
                    if index < order.count - 1 {
                        Button(Localization.moveDown) { move(method, to: index + 1) }
                    }
                }
            }
            .accessibilityIdentifier("pos-payment-method-handle-\(method.rawValue)")
    }

    func move(_ method: POSNonCardPaymentMethod, to index: Int) {
        viewModel.moveMethod(method, to: index, approvalHandler: approvalHandler)
    }

    func targetIndex(of method: POSNonCardPaymentMethod, translation: CGFloat) -> Int {
        POSReorderCalculator.targetIndex(from: order.firstIndex(of: method) ?? 0,
                                         translation: translation,
                                         rowHeights: order.map { rowHeights[$0] ?? 0 },
                                         spacing: rowSpacing)
    }

    /// The dragged row follows the finger. The rows that it passes make room for it.
    func offset(for method: POSNonCardPaymentMethod) -> CGFloat {
        guard let drag else { return 0 }
        guard drag.method != method else { return drag.translation }
        guard let index = order.firstIndex(of: method), let source = order.firstIndex(of: drag.method) else { return 0 }
        let target = targetIndex(of: drag.method, translation: drag.translation)
        let distance = (rowHeights[drag.method] ?? 0) + rowSpacing
        if source < index, index <= target { return -distance }
        if target <= index, index < source { return distance }
        return 0
    }
}

enum POSReorderCalculator {
    /// The index of a dragged row after it passes the middle of each neighboring row.
    static func targetIndex(from source: Int, translation: CGFloat, rowHeights: [CGFloat], spacing: CGFloat) -> Int {
        var target = source
        var passedDistance: CGFloat = 0
        let step = translation < 0 ? -1 : 1
        while rowHeights.indices.contains(target + step) {
            let neighborHeight = rowHeights[target + step]
            guard abs(translation) > passedDistance + spacing + neighborHeight / 2 else { break }
            passedDistance += spacing + neighborHeight
            target += step
        }
        return target
    }
}

private extension POSNonCardPaymentMethod {
    var settingsTitle: String {
        switch self {
        case .cash: TotalsView.SharedLocalization.cashPaymentTitle
        case .scanToPay: POSOtherPaymentMethodsSheet.Localization.scanToPayTitle
        case .markAsPaid: POSOtherPaymentMethodsSheet.Localization.markAsPaidTitle
        }
    }

    var settingsSubtitle: String {
        switch self {
        case .cash: POSSettingsPaymentMethodsCard.Localization.cashSubtitle
        case .scanToPay: POSOtherPaymentMethodsSheet.Localization.scanToPaySubtitle
        case .markAsPaid: POSOtherPaymentMethodsSheet.Localization.markAsPaidSubtitle
        }
    }
}

private extension POSSettingsPaymentMethodsCard {
    enum Constants {
        static let handleWidth: CGFloat = 28
        static let handleHeight: CGFloat = 44
    }

    enum Localization {
        static let title = NSLocalizedString(
            "posSettingsPaymentMethodsCard.title",
            value: "Accepted payment methods",
            comment: "Heading above the payment method switches in the Point of Sale payments settings."
        )
        static let cardTitle = NSLocalizedString(
            "posSettingsPaymentMethodsCard.card.title",
            value: "Card payments",
            comment: "Title of the switch that turns card payments on or off in Point of Sale. It covers card readers and Tap to Pay."
        )
        static let cardSubtitle = NSLocalizedString(
            "posSettingsPaymentMethodsCard.card.subtitle",
            value: "Accept cards with Tap to Pay or a connected reader.",
            comment: "Description of the switch that turns card payments on or off in Point of Sale."
        )
        static let cashSubtitle = NSLocalizedString(
            "posSettingsPaymentMethodsCard.cash.subtitle",
            value: "Accept cash payments and record change.",
            comment: "Description of the switch that turns cash payments on or off in Point of Sale."
        )
        static let saveError = NSLocalizedString(
            "posSettingsPaymentMethodsCard.saveError",
            value: "Your change couldn't be saved. Please try again.",
            comment: "Error shown when a change to the accepted payment methods in Point of Sale can't be saved on the device."
        )
        static let handleLabelFormat = NSLocalizedString(
            "posSettingsPaymentMethodsCard.handle.accessibilityLabel",
            value: "Reorder %1$@",
            comment: "Accessibility label of the handle that changes the position of a payment method. "
                + "%1$@ is the name of the payment method, for example Cash payment."
        )
        static let moveUp = NSLocalizedString(
            "posSettingsPaymentMethodsCard.handle.moveUp",
            value: "Move up",
            comment: "Accessibility action that moves a payment method one position up."
        )
        static let moveDown = NSLocalizedString(
            "posSettingsPaymentMethodsCard.handle.moveDown",
            value: "Move down",
            comment: "Accessibility action that moves a payment method one position down."
        )
    }
}

#if DEBUG
#Preview {
    POSSettingsPaymentMethodsCard(viewModel: POSSettingsPreviewController().paymentsViewModel,
                                  approvalHandler: POSManagerOverrideHandler(session: MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff)))
        .posPadding(\.medium)
        .background(Color.posSurface)
}
#endif
