import SwiftUI

extension View {
    /// The header Close shows exactly when the modal can be dismissed by a tap outside, and runs the content's
    /// close action when it sets one, else the same dismissal.
    func posModalHeader(_ header: POSModalHeaderStyle, dismissAction: (() -> Void)?) -> some View {
        modifier(POSModalHeaderModifier(header: header, dismissAction: dismissAction))
    }

    func posModalFlowBackAction(enabled: Bool,
                                actionEnabled: Bool = true,
                                accessibilityIdentifier: String? = nil,
                                action: @escaping () -> Void) -> some View {
        modifier(POSModalFlowActionModifier<POSModalFlowBackActionKey>(enabled: enabled,
                                                                       actionEnabled: actionEnabled,
                                                                       accessibilityLabel: POSModalHeaderLocalization.backAccessibilityLabel,
                                                                       accessibilityIdentifier: accessibilityIdentifier,
                                                                       action: action))
    }

    func posModalFlowCloseAction(accessibilityIdentifier: String? = nil, action: @escaping () -> Void) -> some View {
        modifier(POSModalFlowActionModifier<POSModalFlowCloseActionKey>(enabled: true,
                                                                        actionEnabled: true,
                                                                        accessibilityLabel: POSModalHeaderLocalization.closeAccessibilityLabel,
                                                                        accessibilityIdentifier: accessibilityIdentifier,
                                                                        action: action))
    }

    /// The header shows the current step's title in place of the modal's title. Step content draws no title of its own.
    func posModalStepTitle(_ title: String, accessibilityIdentifier: String? = nil) -> some View {
        preference(key: POSModalStepTitleKey.self, value: POSModalTitle(text: title, accessibilityIdentifier: accessibilityIdentifier))
    }
}

enum POSModalHeaderStyle: Equatable {
    case none
    case shown(title: String)
}

struct POSModalTitle: Equatable {
    let text: String
    let accessibilityIdentifier: String?
}

extension EnvironmentValues {
    @Entry var posModalHasHeader = false
}

private struct POSModalHeaderModifier: ViewModifier {
    @Environment(\.posMetrics) private var metrics
    let header: POSModalHeaderStyle
    let dismissAction: (() -> Void)?
    @State private var dismissHandler = POSModalFlowAction.Handler()
    @State private var backAction: POSModalFlowAction?
    @State private var contentCloseAction: POSModalFlowAction?
    @State private var stepTitle: POSModalTitle?
    @State private var stepNavigation = POSModalFlowStepNavigation()

    @ViewBuilder
    func body(content: Content) -> some View {
        if case .shown(let title) = header {
            content
                .environment(\.posModalHasHeader, true)
                .onPreferenceChange(POSModalFlowBackActionKey.self) { backAction = $0 }
                .onPreferenceChange(POSModalFlowCloseActionKey.self) { contentCloseAction = $0 }
                .onPreferenceChange(POSModalStepTitleKey.self) { stepTitle = $0 }
                .safeAreaInset(edge: .top, spacing: metrics.spacing.none) {
                    POSModalHeaderView(header: POSModalHeader(title: stepTitle ?? POSModalTitle(text: title, accessibilityIdentifier: nil),
                                                              back: backAction,
                                                              close: closeAction))
                        .background(Color.posSurfaceBright)
                }
                .environment(\.posModalFlowStepNavigation, stepNavigation)
        } else {
            content
        }
    }

    private var closeAction: POSModalFlowAction? {
        let dismiss = dismissAction.map { action in
            dismissHandler.action = action
            return POSModalFlowAction(handler: dismissHandler,
                                      isEnabled: true,
                                      accessibilityLabel: POSModalHeaderLocalization.closeAccessibilityLabel,
                                      accessibilityIdentifier: nil)
        }
        return POSModalHeader.closeAction(content: contentCloseAction, dismiss: dismiss)
    }
}

/// Close is on the left until a step offers Back; then Back takes the left and Close moves to the right.
enum POSModalHeader: Equatable {
    case title(POSModalTitle)
    case close(title: POSModalTitle, close: POSModalFlowAction)
    case back(title: POSModalTitle, back: POSModalFlowAction, close: POSModalFlowAction?)

    enum LeadingKind {
        case back
        case close
    }

    init(title: POSModalTitle, back: POSModalFlowAction?, close: POSModalFlowAction?) {
        switch (back, close) {
        case let (back?, close):
            self = .back(title: title, back: back, close: close)
        case let (nil, close?):
            self = .close(title: title, close: close)
        case (nil, nil):
            self = .title(title)
        }
    }

    static func closeAction(content: POSModalFlowAction?, dismiss: POSModalFlowAction?) -> POSModalFlowAction? {
        dismiss.map { content ?? $0 }
    }

    var title: POSModalTitle {
        switch self {
        case .title(let title), .close(let title, _), .back(let title, _, _):
            title
        }
    }

    var leadingKind: LeadingKind? {
        switch self {
        case .title:
            nil
        case .close:
            .close
        case .back:
            .back
        }
    }

    var trailingClose: POSModalFlowAction? {
        guard case .back(_, _, let close) = self else {
            return nil
        }
        return close
    }
}

private struct POSModalHeaderView: View {
    @Environment(\.posModalFlowStepNavigation) private var stepNavigation
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.posMetrics) private var metrics
    @AccessibilityFocusState private var isTitleFocused: Bool
    let header: POSModalHeader

    @ViewBuilder
    var body: some View {
        Group {
            if horizontalSizeClass == .compact {
                POSPageHeaderView(title: header.title.text,
                                  titleAccessibilityIdentifier: titleAccessibilityIdentifier,
                                  titleAccessibilityFocus: $isTitleFocused,
                                  leadingContent: { leadingSlot },
                                  trailingContent: { trailingSlot })
            } else {
                // Equal slots on both sides keep the title centered whichever buttons show.
                HStack(spacing: metrics.spacing.medium) {
                    leadingSlot
                        .frame(width: POSHeaderLayoutConstants.minHeight, alignment: .leading)
                    Text(header.title.text)
                        .font(.posHeadingBold)
                        .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
                        .foregroundStyle(Color.posOnSurface)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(titleAccessibilityIdentifier)
                        .accessibilityFocused($isTitleFocused)
                    trailingSlot
                        .frame(width: POSHeaderLayoutConstants.minHeight, alignment: .trailing)
                }
                .frame(minHeight: POSHeaderLayoutConstants.minHeight)
                .padding(.horizontal, metrics.padding.medium)
                .padding(.vertical, metrics.padding.medium)
            }
        }
        // Ignore the back button set by the page under the modal.
        .environment(\.posHeaderBackButtonConfiguration, nil)
        .environment(\.posHeaderBackButtonIcon, nil)
        .onAppear { isTitleFocused = true }
        .onChange(of: header.title) { isTitleFocused = true }
    }

    private var titleAccessibilityIdentifier: String {
        header.title.accessibilityIdentifier ?? Constants.titleAccessibilityIdentifier
    }

    /// Both leading buttons share one slot, so the title stays in place while they crossfade.
    private var leadingSlot: some View {
        ZStack {
            if let leading = leadingButtonConfiguration, let kind = header.leadingKind {
                POSPageHeaderBackButton(configuration: leading)
                    .id(kind)
                    .transition(.opacity)
            }
        }
        .frame(minHeight: POSHeaderLayoutConstants.minHeight)
        .animation(.default, value: header.leadingKind)
    }

    private var trailingSlot: some View {
        ZStack {
            if let closeAction = header.trailingClose {
                POSPageHeaderBackButton(configuration: closeConfiguration(for: closeAction))
                    .transition(.opacity)
            }
        }
        .animation(.default, value: header.trailingClose != nil)
    }

    private var leadingButtonConfiguration: POSPageHeaderBackButtonConfiguration? {
        switch header {
        case .title:
            return nil
        case .back(_, let backAction, _):
            return .init(state: backAction.isEnabled ? .enabled : .disabled,
                         action: {
                guard stepNavigation?.isSettled != false else {
                    return
                }
                stepNavigation?.goBackwardOnNextStep()
                backAction.perform()
            },
                         accessibilityIdentifier: backAction.accessibilityIdentifier ?? Constants.backAccessibilityIdentifier,
                         accessibilityLabel: POSModalHeaderLocalization.backAccessibilityLabel)
        case .close(_, let closeAction):
            return closeConfiguration(for: closeAction)
        }
    }

    private func closeConfiguration(for closeAction: POSModalFlowAction) -> POSPageHeaderBackButtonConfiguration {
        .init(state: .enabled,
              action: { closeAction.perform() },
              buttonIcon: Constants.closeIcon,
              accessibilityIdentifier: closeAction.accessibilityIdentifier ?? Constants.closeAccessibilityIdentifier,
              accessibilityLabel: closeAction.accessibilityLabel)
    }
}

private extension POSModalHeaderView {
    enum Constants {
        static let closeIcon = "xmark"
        static let backAccessibilityIdentifier = "pos-modal-flow-back-button"
        static let closeAccessibilityIdentifier = "pos-modal-flow-close-button"
        static let titleAccessibilityIdentifier = "pos-modal-header-title"
    }
}

private enum POSModalHeaderLocalization {
    static let backAccessibilityLabel = NSLocalizedString(
        "pos.modalFlowHeader.backButton.accessibilityLabel",
        value: "Back",
        comment: "Accessibility label of the back arrow in the header of a POS modal.")

    static let closeAccessibilityLabel = NSLocalizedString(
        "pos.modalFlowHeader.closeButton.accessibilityLabel",
        value: "Close",
        comment: "Accessibility label of the X in the header of a POS modal.")
}

private struct POSModalFlowActionModifier<Key: PreferenceKey>: ViewModifier where Key.Value == POSModalFlowAction? {
    let enabled: Bool
    let actionEnabled: Bool
    let accessibilityLabel: String
    let accessibilityIdentifier: String?
    let action: () -> Void
    @State private var handler = POSModalFlowAction.Handler()

    func body(content: Content) -> some View {
        content
            .preference(key: Key.self, value: enabled ? updatedFlowAction : nil)
    }

    private var updatedFlowAction: POSModalFlowAction {
        handler.action = action
        return POSModalFlowAction(handler: handler,
                                  isEnabled: actionEnabled,
                                  accessibilityLabel: accessibilityLabel,
                                  accessibilityIdentifier: accessibilityIdentifier)
    }
}

/// The closure lives in a shared handler, so the preference value doesn't change on every render.
struct POSModalFlowAction: Equatable {
    final class Handler {
        var action: () -> Void = {}
    }

    let handler: Handler
    let isEnabled: Bool
    let accessibilityLabel: String
    let accessibilityIdentifier: String?

    func perform() {
        handler.action()
    }

    static func == (lhs: POSModalFlowAction, rhs: POSModalFlowAction) -> Bool {
        lhs.handler === rhs.handler
            && lhs.isEnabled == rhs.isEnabled
            && lhs.accessibilityLabel == rhs.accessibilityLabel
            && lhs.accessibilityIdentifier == rhs.accessibilityIdentifier
    }
}

struct POSModalFlowBackActionKey: PreferenceKey {
    static var defaultValue: POSModalFlowAction? { nil }

    static func reduce(value: inout POSModalFlowAction?, nextValue: () -> POSModalFlowAction?) {
        value = value ?? nextValue()
    }
}

struct POSModalFlowCloseActionKey: PreferenceKey {
    static var defaultValue: POSModalFlowAction? { nil }

    static func reduce(value: inout POSModalFlowAction?, nextValue: () -> POSModalFlowAction?) {
        value = value ?? nextValue()
    }
}

private struct POSModalStepTitleKey: PreferenceKey {
    static let defaultValue: POSModalTitle? = nil

    static func reduce(value: inout POSModalTitle?, nextValue: () -> POSModalTitle?) {
        value = value ?? nextValue()
    }
}
