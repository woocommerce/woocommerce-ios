import SwiftUI

extension View {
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

    func posModalStepTitle(_ title: String?, reservingHeightFor titles: [String] = [], accessibilityIdentifier: String? = nil) -> some View {
        preference(key: POSModalStepTitleKey.self, value: title.map {
            POSModalTitle(text: $0, accessibilityIdentifier: accessibilityIdentifier, reservedTexts: titles)
        })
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
    var reservedTexts: [String] = []
}

enum POSModalHeaderTitle: Equatable {
    case shown(POSModalTitle)
    case hidden

    init(header: POSModalHeaderStyle, stepTitle: POSModalTitle?) {
        switch (stepTitle, header) {
        case (let title?, _):
            self = .shown(title)
        case (nil, .shown(let title)):
            self = .shown(POSModalTitle(text: title, accessibilityIdentifier: nil))
        case (nil, .none), (nil, .untitled):
            self = .hidden
        }
    }
}

extension EnvironmentValues {
    @Entry var posModalHasHeader = false
    @Entry var posModalHeaderOverlaysContent = false
}

private struct POSModalHeaderModifier: ViewModifier {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let header: POSModalHeaderStyle
    let dismissAction: (() -> Void)?
    @State private var dismissHandler = POSModalFlowAction.Handler()
    @State private var backAction: POSModalFlowAction?
    @State private var contentCloseAction: POSModalFlowAction?
    @State private var stepTitle: POSModalTitle?
    @State private var hasDismissButton = false
    @State private var stepNavigation = POSModalFlowStepNavigation()

    @ViewBuilder
    func body(content: Content) -> some View {
        if header != .none {
            content
                .environment(\.posModalHasHeader, true)
                .environment(\.posModalHeaderOverlaysContent, overlaysContent)
                .onPreferenceChange(POSModalFlowBackActionKey.self) { backAction = $0 }
                .onPreferenceChange(POSModalFlowCloseActionKey.self) { contentCloseAction = $0 }
                .onPreferenceChange(POSModalStepTitleKey.self) { stepTitle = $0 }
                .onPreferenceChange(POSModalDismissButtonKey.self) { hasDismissButton = $0 }
                .safeAreaInset(edge: .top, spacing: metrics.spacing.none) {
                    headerView
                        .background(overlaysContent ? Color.clear : Color.posSurfaceBright)
                        .frame(height: overlaysContent ? metrics.spacing.none : nil, alignment: .top)
                }
                .environment(\.posModalFlowStepNavigation, stepNavigation)
        } else {
            content
        }
    }

    private var headerView: some View {
        POSModalHeaderView(header: POSModalHeader(title: headerTitle,
                                                  back: backAction,
                                                  close: closeAction))
    }

    private var overlaysContent: Bool {
        POSModalHeader.overlaysContent(isCompact: horizontalSizeClass == .compact, title: headerTitle, hasBack: backAction != nil)
    }

    private var headerTitle: POSModalHeaderTitle {
        POSModalHeaderTitle(header: header, stepTitle: stepTitle)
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

    static func overlaysContent(isCompact: Bool, title: POSModalHeaderTitle, hasBack: Bool) -> Bool {
        !isCompact && title == .hidden && !hasBack
    }

    static func closeAction(content: POSModalFlowAction?, dismiss: POSModalFlowAction?, hasDismissButton: Bool) -> POSModalFlowAction? {
        guard !hasDismissButton else {
            return nil
        }
        return dismiss.map { content ?? $0 }
    }

    var reservesButtonSlots: Bool {
        if case .title = self {
            return false
        }
        return true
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

    var body: some View {
        HStack(spacing: metrics.spacing.medium) {
            if header.reservesButtonSlots {
                leadingSlot
                    .frame(width: slotWidth, alignment: .leading)
            }
            title
                .frame(maxWidth: .infinity)
            if header.reservesButtonSlots {
                trailingSlot
                    .frame(width: slotWidth, alignment: .trailing)
            }
        }
        .frame(minHeight: POSHeaderLayoutConstants.minHeight)
        .modifier(POSModalHeaderPadding(isCompact: isCompact))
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

    private var isCompact: Bool {
        horizontalSizeClass == .compact
    }

    private var slotWidth: CGFloat {
        isCompact ? POSHeaderLayoutConstants.compactBackButtonSize : POSHeaderLayoutConstants.minHeight
    }

    @ViewBuilder
    private var title: some View {
        switch header.title {
        case .shown(let title):
            ZStack {
                ForEach(title.reservedTexts.indices, id: \.self) { index in
                    titleText(title.reservedTexts[index])
                        .hidden()
                        .accessibilityHidden(true)
                }
                titleText(title.text)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(titleAccessibilityIdentifier(for: title))
                    .accessibilityFocused($isTitleFocused)
            }
        case .hidden:
            Spacer(minLength: metrics.spacing.none)
        }
    }

    private func titleText(_ text: String) -> some View {
        Text(text)
            .font(.posBodyXLargeBold)
            .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
            .foregroundStyle(Color.posOnSurface)
            .multilineTextAlignment(.center)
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

private struct POSModalHeaderPadding: ViewModifier {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.posHeaderTopPadding) private var topPadding
    @Environment(\.posModalCompactStyle) private var compactStyle
    let isCompact: Bool

    func body(content: Content) -> some View {
        if isCompact {
            content
                .posContentPadding(.horizontal, compactStyle == .bottomSheet ? metrics.padding.none : metrics.padding.medium)
                .padding(.top, topPadding ?? metrics.padding.medium)
                .padding(.bottom, metrics.padding.large)
        } else {
            content
                .padding(.horizontal, metrics.padding.xLarge)
                .padding(.top, topPadding ?? metrics.padding.xLarge)
                .padding(.bottom, metrics.padding.medium)
        }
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
