import SwiftUI

/// The only content a POS dialog can have. Present it with `posDialog`, which draws the card, the header and the width.
struct POSDialog {
    typealias Action = PointOfSaleFlowButtonConfiguration.ButtonConfig

    struct CloseAction {
        let accessibilityIdentifier: String?
        let action: () -> Void

        init(accessibilityIdentifier: String? = nil, action: @escaping () -> Void) {
            self.accessibilityIdentifier = accessibilityIdentifier
            self.action = action
        }
    }

    enum Dismissal {
        case button(Action)
        case closeButton(CloseAction, secondaryAction: Action? = nil)

        var secondaryAction: Action? {
            switch self {
            case .button(let action), .closeButton(_, let action?):
                action
            case .closeButton(_, nil):
                nil
            }
        }

        var closeAction: CloseAction? {
            guard case .closeButton(let closeAction, _) = self else {
                return nil
            }
            return closeAction
        }
    }

    enum Icon {
        case exclamationMark
        case errorXMark
    }

    let icon: Icon
    let title: String
    let message: String
    let primaryAction: Action
    let dismissal: Dismissal
    let maximumDynamicTypeSize: DynamicTypeSize

    init(icon: Icon,
         title: String,
         message: String,
         primaryAction: Action,
         dismissal: Dismissal,
         maximumDynamicTypeSize: DynamicTypeSize = .accessibility5) {
        self.icon = icon
        self.title = title
        self.message = message
        self.primaryAction = primaryAction
        self.dismissal = dismissal
        self.maximumDynamicTypeSize = maximumDynamicTypeSize
    }
}

extension POSModalStyle {
    static let dialog = POSModalStyle(size: .medium, height: .hug, header: .untitled, compactStyle: .dialog)
}

extension View {
    func posDialog(isPresented: Binding<Bool>,
                   onDismiss: (() -> Void)? = nil,
                   onAppear: (() -> Void)? = nil,
                   dialog: @escaping () -> POSDialog) -> some View {
        posModal(isPresented: isPresented, style: .dialog, onDismiss: onDismiss) {
            POSDialogView(dialog: dialog())
                .onAppear(perform: onAppear)
        }
    }

    func posDialog<Item: Identifiable & Equatable>(item: Binding<Item?>,
                                                   onDismiss: (() -> Void)? = nil,
                                                   onDismissCompleted: ((Item) -> Void)? = nil,
                                                   dialog: @escaping (Item) -> POSDialog) -> some View {
        posModal(item: item, style: .dialog, onDismiss: onDismiss, onDismissCompleted: onDismissCompleted) { item in
            POSDialogView(dialog: dialog(item))
        }
    }
}

struct POSDialogView: View {
    @Environment(\.posMetrics) private var metrics
    let dialog: POSDialog

    var body: some View {
        VStack(spacing: metrics.spacing.xLarge) {
            switch dialog.icon {
            case .exclamationMark:
                POSErrorExclamationMark(size: .dialog)
            case .errorXMark:
                POSErrorXMark(size: .dialog)
            }

            ViewThatFits(in: .vertical) {
                message
                ScrollView(.vertical) {
                    message
                }
            }

            POSFlowButtonsView(configuration: .init(primaryButton: dialog.primaryAction, secondaryButton: dialog.dismissal.secondaryAction))
        }
        .posModalCardPadding()
        .dynamicTypeSize(...dialog.maximumDynamicTypeSize)
        .posModalStepTitle(dialog.title)
        .posDialogDismissal(dialog.dismissal)
    }

    private var message: some View {
        Text(dialog.message)
            .font(.posBodyLargeRegular())
            .foregroundStyle(Color.posOnSurface)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}

private extension View {
    @ViewBuilder
    func posDialogDismissal(_ dismissal: POSDialog.Dismissal) -> some View {
        if let closeAction = dismissal.closeAction {
            posModalFlowCloseAction(accessibilityIdentifier: closeAction.accessibilityIdentifier, action: closeAction.action)
        } else {
            posModalDismissButton()
        }
    }
}

#if DEBUG
#Preview("Close and secondary action") {
    POSDialogView(dialog: .init(icon: .exclamationMark,
                                title: "Receipt didn't print",
                                message: "The printer is out of paper.",
                                primaryAction: .init(title: "Retry", action: {}),
                                dismissal: .closeButton(.init(action: {}),
                                                        secondaryAction: .init(title: "Email receipt", action: {}))))
}

#Preview("Cancel button") {
    POSDialogView(dialog: .init(icon: .errorXMark,
                                title: "Catalog update failed",
                                message: "Check your connection and try again.",
                                primaryAction: .init(title: "Retry", action: {}),
                                dismissal: .button(.init(title: "Cancel", action: {}))))
}
#endif
