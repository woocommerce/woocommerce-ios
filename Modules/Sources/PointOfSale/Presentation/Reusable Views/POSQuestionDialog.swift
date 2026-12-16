import SwiftUI

struct POSQuestionDialog {
    typealias Action = PointOfSaleFlowButtonConfiguration.ButtonConfig

    let title: String
    let message: String
    let primaryAction: Action
    let cancelAction: Action
}

extension POSModalStyle {
    static let questionDialog = POSModalStyle(size: .medium, height: .hug, header: .untitled, compactStyle: .dialog)
}

extension View {
    func posQuestionDialog(isPresented: Binding<Bool>,
                           onDismiss: (() -> Void)? = nil,
                           onAppear: (() -> Void)? = nil,
                           dialog: @escaping () -> POSQuestionDialog) -> some View {
        posModal(isPresented: isPresented, style: .questionDialog, onDismiss: onDismiss) {
            POSQuestionDialogView(dialog: dialog())
                .onAppear(perform: onAppear)
        }
    }

    func posQuestionDialog<Item: Identifiable & Equatable>(item: Binding<Item?>,
                                                           onDismiss: (() -> Void)? = nil,
                                                           onDismissCompleted: ((Item) -> Void)? = nil,
                                                           dialog: @escaping (Item) -> POSQuestionDialog) -> some View {
        posModal(item: item, style: .questionDialog, onDismiss: onDismiss, onDismissCompleted: onDismissCompleted) { item in
            POSQuestionDialogView(dialog: dialog(item))
        }
    }
}

struct POSQuestionDialogView: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let dialog: POSQuestionDialog

    var body: some View {
        VStack(spacing: metrics.spacing.xLarge) {
            ViewThatFits(in: .vertical) {
                message
                ScrollView(.vertical) {
                    message
                }
            }

            if POSFlowButtonsView.usesStackedLayout(horizontalSizeClass: horizontalSizeClass) {
                VStack(spacing: metrics.spacing.medium) {
                    primaryButton
                    cancelButton
                }
            } else {
                HStack(spacing: metrics.spacing.medium) {
                    cancelButton
                    primaryButton
                }
            }
        }
        .posModalCardPadding(metrics.padding.medium)
        .posModalStepTitle(dialog.title)
        .posModalDismissButton()
    }

    private var message: some View {
        Text(dialog.message)
            .font(.posBodyLargeRegular())
            .foregroundStyle(Color.posOnSurface)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }

    private var primaryButton: some View {
        button(for: dialog.primaryAction)
            .buttonStyle(POSFilledButtonStyle(size: .normal))
    }

    private var cancelButton: some View {
        button(for: dialog.cancelAction)
            .buttonStyle(POSTextButtonStyle(size: .normal))
    }

    @ViewBuilder
    private func button(for action: POSQuestionDialog.Action) -> some View {
        let button = Button(action.title, action: action.action)
            .disabled(!action.isEnabled)

        if let accessibilityIdentifier = action.accessibilityIdentifier {
            button.accessibilityIdentifier(accessibilityIdentifier)
        } else {
            button
        }
    }
}

#if DEBUG
#Preview("Compact") {
    POSQuestionDialogView(dialog: .init(title: "Exit Point of Sale mode?",
                                        message: "Any orders in progress will be lost.",
                                        primaryAction: .init(title: "Exit", action: {}),
                                        cancelAction: .init(title: "Cancel", action: {})))
    .environment(\.horizontalSizeClass, .compact)
}

#Preview("Regular") {
    POSQuestionDialogView(dialog: .init(title: "Exit Point of Sale mode?",
                                        message: "Any orders in progress will be lost.",
                                        primaryAction: .init(title: "Exit", action: {}),
                                        cancelAction: .init(title: "Cancel", action: {})))
    .environment(\.horizontalSizeClass, .regular)
}
#endif
