import SwiftUI

/// The only content a POS dialog can have. Present it with `posDialog`, which draws the card, the corner X and the width.
struct POSDialog {
    typealias Action = PointOfSaleFlowButtonConfiguration.ButtonConfig

    struct CloseAction {
        let accessibilityLabel: String
        let accessibilityIdentifier: String?
        let action: () -> Void

        init(accessibilityLabel: String, accessibilityIdentifier: String? = nil, action: @escaping () -> Void) {
            self.accessibilityLabel = accessibilityLabel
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

    let icon: Icon?
    let title: String
    let message: String
    let primaryAction: Action
    let dismissal: Dismissal
    let maximumDynamicTypeSize: DynamicTypeSize

    init(icon: Icon? = nil,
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
    static let dialog = POSModalStyle(size: .medium, height: .hug, header: .none, compactStyle: .dialog)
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
            if let closeAction = dialog.dismissal.closeAction {
                POSModalCloseButton(accessibilityLabel: closeAction.accessibilityLabel,
                                    accessibilityIdentifier: closeAction.accessibilityIdentifier,
                                    fontStyle: .posButtonSymbolLarge,
                                    closeAction: closeAction.action)
            }

            switch dialog.icon {
            case .exclamationMark:
                POSErrorExclamationMark(size: .dialog)
            case .errorXMark:
                POSErrorXMark(size: .dialog)
            case nil:
                EmptyView()
            }

            ViewThatFits(in: .vertical) {
                texts
                ScrollView(.vertical) {
                    texts
                }
            }

            POSFlowButtonsView(configuration: .init(primaryButton: dialog.primaryAction, secondaryButton: dialog.dismissal.secondaryAction))
        }
        .padding(metrics.padding.medium)
        .dynamicTypeSize(...dialog.maximumDynamicTypeSize)
    }

    private var texts: some View {
        VStack(spacing: metrics.spacing.xLarge) {
            Text(dialog.title)
                .font(.posHeadingBold)
                .accessibilityAddTraits(.isHeader)
            Text(dialog.message)
                .font(.posBodyLargeRegular())
        }
        .foregroundStyle(Color.posOnSurface)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }
}

#if DEBUG
#Preview("Compact") {
    POSDialogView(dialog: .init(title: "Exit Point of Sale mode?",
                                message: "Any orders in progress will be lost.",
                                primaryAction: .init(title: "Exit", action: {}),
                                dismissal: .closeButton(.init(accessibilityLabel: "Close", action: {}))))
    .environment(\.horizontalSizeClass, .compact)
}

#Preview("With icon") {
    POSDialogView(dialog: .init(icon: .exclamationMark,
                                title: "Receipt didn't print",
                                message: "The printer is out of paper.",
                                primaryAction: .init(title: "Retry", action: {}),
                                dismissal: .closeButton(.init(accessibilityLabel: "Close", action: {}),
                                                        secondaryAction: .init(title: "Email receipt", action: {}))))
}

#Preview("Regular") {
    POSDialogView(dialog: .init(title: "Exit Point of Sale mode?",
                                message: "Any orders in progress will be lost.",
                                primaryAction: .init(title: "Exit", action: {}),
                                dismissal: .button(.init(title: "Cancel", action: {}))))
    .environment(\.horizontalSizeClass, .regular)
}
#endif
