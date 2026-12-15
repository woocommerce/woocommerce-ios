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

    func posModalDismissButton() -> some View {
        preference(key: POSModalDismissButtonKey.self, value: true)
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
    case untitled
}

struct POSModalTitle: Equatable {
    let text: String
    let accessibilityIdentifier: String?
}

enum POSModalContentTitle: Equatable {
    case step(POSModalTitle)
    case status

    init?(stepTitle: POSModalTitle?, hasStatusContent: Bool) {
        switch (stepTitle, hasStatusContent) {
        case (_, true):
            self = .status
        case (let title?, false):
            self = .step(title)
        case (nil, false):
            return nil
        }
    }
}

enum POSModalHeaderTitle: Equatable {
    case shown(POSModalTitle)
    case hidden

    init(header: POSModalHeaderStyle, contentTitle: POSModalContentTitle?) {
        switch (contentTitle, header) {
        case (.step(let title), _):
            self = .shown(title)
        case (nil, .shown(let title)):
            self = .shown(POSModalTitle(text: title, accessibilityIdentifier: nil))
        case (.status, _), (nil, .none), (nil, .untitled):
            self = .hidden
        }
    }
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
    @State private var hasStatusContent = false
    @State private var hasDismissButton = false
    @State private var stepNavigation = POSModalFlowStepNavigation()

    @ViewBuilder
    func body(content: Content) -> some View {
        if header != .none {
            content
                .environment(\.posModalHasHeader, true)
                .onPreferenceChange(POSModalFlowBackActionKey.self) { backAction = $0 }
                .onPreferenceChange(POSModalFlowCloseActionKey.self) { contentCloseAction = $0 }
                .onPreferenceChange(POSModalStepTitleKey.self) { stepTitle = $0 }
                .onPreferenceChange(POSModalStatusContentKey.self) { hasStatusContent = $0 }
                .onPreferenceChange(POSModalDismissButtonKey.self) { hasDismissButton = $0 }
                .safeAreaInset(edge: .top, spacing: metrics.spacing.none) {
                    POSModalHeaderView(header: POSModalHeader(title: headerTitle,
                                                              back: backAction,
                                                              close: closeAction))
                        .background(Color.posSurfaceBright)
                }
                .environment(\.posModalFlowStepNavigation, stepNavigation)
        } else {
            content
        }
    }

    private var headerTitle: POSModalHeaderTitle {
        POSModalHeaderTitle(header: header, contentTitle: POSModalContentTitle(stepTitle: stepTitle, hasStatusContent: hasStatusContent))
    }

    private var closeAction: POSModalFlowAction? {
        let dismiss = dismissAction.map { action in
            dismissHandler.action = action
            return POSModalFlowAction(handler: dismissHandler,
                                      isEnabled: true,
                                      accessibilityLabel: POSModalHeaderLocalization.closeAccessibilityLabel,
                                      accessibilityIdentifier: nil)
        }
        return POSModalHeader.closeAction(content: contentCloseAction, dismiss: dismiss, hasDismissButton: hasDismissButton)
    }
}

enum POSModalHeader: Equatable {
    case title(POSModalHeaderTitle)
    case close(title: POSModalHeaderTitle, close: POSModalFlowAction)
    case back(title: POSModalHeaderTitle, back: POSModalFlowAction, close: POSModalFlowAction?)

    init(title: POSModalHeaderTitle, back: POSModalFlowAction?, close: POSModalFlowAction?) {
        switch (back, close) {
        case let (back?, close):
            self = .back(title: title, back: back, close: close)
        case let (nil, close?):
            self = .close(title: title, close: close)
        case (nil, nil):
            self = .title(title)
        }
    }

    static func closeAction(content: POSModalFlowAction?, dismiss: POSModalFlowAction?, hasDismissButton: Bool) -> POSModalFlowAction? {
        guard !hasDismissButton else {
            return nil
        }
        return dismiss.map { content ?? $0 }
    }

    var title: POSModalHeaderTitle {
        switch self {
        case .title(let title), .close(let title, _), .back(let title, _, _):
            title
        }
    }

    var leadingBack: POSModalFlowAction? {
        guard case .back(_, let back, _) = self else {
            return nil
        }
        return back
    }

    var trailingClose: POSModalFlowAction? {
        switch self {
        case .title:
            nil
        case .close(_, let close):
            close
        case .back(_, _, let close):
            close
        }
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
                compactHeader
            } else {
                // Equal slots on both sides keep the title centered whichever buttons show.
                HStack(spacing: metrics.spacing.medium) {
                    leadingSlot
                        .frame(width: POSHeaderLayoutConstants.minHeight, alignment: .leading)
                    regularTitle
                        .frame(maxWidth: .infinity)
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
        .task(id: header.title) {
            await Task.yield()
            guard !Task.isCancelled else {
                return
            }
            isTitleFocused = header.title != .hidden
        }
    }

    @ViewBuilder
    private var compactHeader: some View {
        switch header.title {
        case .shown(let title):
            POSPageHeaderView(title: title.text,
                              titleAccessibilityIdentifier: titleAccessibilityIdentifier(for: title),
                              titleAccessibilityFocus: $isTitleFocused,
                              leadingContent: { leadingSlot },
                              trailingContent: { trailingSlot })
        case .hidden:
            POSPageHeaderView(title: "",
                              leadingContent: { leadingSlot },
                              trailingContent: { trailingSlot })
        }
    }

    @ViewBuilder
    private var regularTitle: some View {
        switch header.title {
        case .shown(let title):
            Text(title.text)
                .font(.posHeadingBold)
                .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
                .foregroundStyle(Color.posOnSurface)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(titleAccessibilityIdentifier(for: title))
                .accessibilityFocused($isTitleFocused)
        case .hidden:
            Spacer(minLength: metrics.spacing.none)
        }
    }

    private func titleAccessibilityIdentifier(for title: POSModalTitle) -> String {
        title.accessibilityIdentifier ?? Constants.titleAccessibilityIdentifier
    }

    private var leadingSlot: some View {
        ZStack {
            if let backAction = header.leadingBack {
                POSPageHeaderBackButton(configuration: backConfiguration(for: backAction))
                    .transition(.opacity)
            }
        }
        .frame(minHeight: POSHeaderLayoutConstants.minHeight)
        .animation(.default, value: header.leadingBack != nil)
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

    private func backConfiguration(for backAction: POSModalFlowAction) -> POSPageHeaderBackButtonConfiguration {
        .init(state: backAction.isEnabled ? .enabled : .disabled,
              action: {
            guard stepNavigation?.isSettled != false else {
                return
            }
            stepNavigation?.goBackwardOnNextStep()
            backAction.perform()
        },
              accessibilityIdentifier: backAction.accessibilityIdentifier ?? Constants.backAccessibilityIdentifier,
              accessibilityLabel: POSModalHeaderLocalization.backAccessibilityLabel)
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

private struct POSModalDismissButtonKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

private struct POSModalStatusContentKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

struct POSModalStatusContent<Icon: View, Message: View, Actions: View>: View {
    @Environment(\.posMetrics) private var metrics
    @AccessibilityFocusState private var isTitleFocused: Bool
    private let title: String
    private let titleAccessibilityIdentifier: String?
    private let icon: Icon
    private let message: Message
    private let actions: Actions

    init(title: String,
         titleAccessibilityIdentifier: String? = nil,
         @ViewBuilder icon: () -> Icon,
         @ViewBuilder message: () -> Message,
         @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.titleAccessibilityIdentifier = titleAccessibilityIdentifier
        self.icon = icon()
        self.message = message()
        self.actions = actions()
    }

    var body: some View {
        layout
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .contain)
            .preference(key: POSModalStatusContentKey.self, value: true)
            .onAppear { isTitleFocused = true }
    }

    @ViewBuilder
    private var layout: some View {
        if Actions.self == EmptyView.self {
            explanation
        } else {
            VStack(spacing: metrics.spacing.none) {
                explanation
                    .frame(maxWidth: .infinity)
                    .scrollVerticallyIfNeeded()
                Spacer(minLength: metrics.spacing.large)
                actions
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var explanation: some View {
        VStack(spacing: metrics.spacing.large) {
            icon
            VStack(spacing: metrics.spacing.medium) {
                Text(title)
                    .font(.posHeadingBold)
                    .foregroundStyle(Color.posOnSurface)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(titleAccessibilityIdentifier ?? POSModalStatusContentConstants.titleAccessibilityIdentifier)
                    .accessibilityFocused($isTitleFocused)
                message
            }
        }
    }
}

extension POSModalStatusContent where Actions == EmptyView {
    init(title: String,
         titleAccessibilityIdentifier: String? = nil,
         @ViewBuilder icon: () -> Icon,
         @ViewBuilder message: () -> Message) {
        self.init(title: title, titleAccessibilityIdentifier: titleAccessibilityIdentifier, icon: icon, message: message) {
            EmptyView()
        }
    }
}

extension POSModalStatusContent where Message == EmptyView, Actions == EmptyView {
    init(title: String, titleAccessibilityIdentifier: String? = nil, @ViewBuilder icon: () -> Icon) {
        self.init(title: title, titleAccessibilityIdentifier: titleAccessibilityIdentifier, icon: icon) {
            EmptyView()
        }
    }
}

private enum POSModalStatusContentConstants {
    static let titleAccessibilityIdentifier = "pos-modal-status-title"
}

#if DEBUG
#Preview("Status content") {
    POSModalStatusContent(title: "Reader connected") {
        PointOfSaleAssets.checkCircle.decorativeImage
    } message: {
        Text("You can take card payments now.")
            .font(.posBodyLargeRegular())
    } actions: {
        Button("Done") {}
            .buttonStyle(POSFilledButtonStyle(size: .normal))
    }
    .posModalPadding()
}
#endif
