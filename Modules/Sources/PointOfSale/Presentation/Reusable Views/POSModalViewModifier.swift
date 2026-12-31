import SwiftUI

/// How a POS modal is shown on phone. Regular width always shows a centered card.
enum POSModalCompactStyle: Equatable {
    case dialog
    case bottomSheet
    case fullScreen(preservesOnLock: Bool = false)

    var preservesOnLock: Bool {
        guard case .fullScreen(let preservesOnLock) = self else { return false }
        return preservesOnLock
    }
}

struct POSRootModalViewModifier: ViewModifier {
    @Environment(\.posMetrics) private var metrics
    @EnvironmentObject var modalManager: POSModalManager
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.posHeaderTopPadding) private var topPadding
    @Environment(\.posAccessSession) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bottomSheetDragOffset: CGFloat = 0

    static let animationDuration = Constants.animationDuration
    private let scaleTransitionAmount = Constants.scaleTransitionAmount

    private var isFullScreen: Bool {
        (modalManager.isFullScreen || horizontalSizeClass == .compact) && !isCompactDialog && !isCompactBottomSheet
    }

    private var cardStyle: POSModalStyle? {
        isFullScreen || horizontalSizeClass == .compact ? nil : modalManager.style
    }

    /// Narrow iPad windows are compact too, but keep the iPad animation.
    private var slidesFromBottom: Bool {
        isFullScreen && horizontalSizeClass == .compact && UIDevice.current.userInterfaceIdiom == .phone
    }

    private var isCompactDialog: Bool {
        isCompactStyle(.dialog)
    }

    private var isCompactBottomSheet: Bool {
        isCompactStyle(.bottomSheet)
    }

    private func isCompactStyle(_ style: POSModalCompactStyle) -> Bool {
        activeCompactStyle == style
    }

    private var activeCompactStyle: POSModalCompactStyle? {
        horizontalSizeClass == .compact && !modalManager.isFullScreen ? modalManager.style?.compactStyle : nil
    }

    private var dismissActionIfAllowed: (() -> Void)? {
        guard modalManager.allowsInteractiveDismissal else {
            return nil
        }
        return { modalManager.dismiss() }
    }

    func body(content: Content) -> some View {
        content
            .blur(radius: modalManager.isPresented ? 8 : 0)
            .allowsHitTesting(!modalManager.isPresented)
            .accessibilityElement(children: .contain)
            .accessibilityHidden(modalManager.isPresented)
            .overlay {
                GeometryReader { geometry in
                    let modalPadding = isFullScreen ? metrics.padding.none : metrics.padding.medium
                    ZStack {
                        if modalManager.isPresented {
                            Color.posSurfaceDim.opacity(0.8)
                                .edgesIgnoringSafeArea(.all)
                                .onTapGesture {
                                    if modalManager.allowsInteractiveDismissal {
                                        modalManager.dismiss()
                                    }
                                }
                                .accessibilityHidden(true)
                            // Don't scale/fade in the backdrop
                                .animation(nil, value: modalManager.isPresented)
                            // Phone full-screen: paint the bright surface as a sibling above the dim
                            // backdrop so the screen reads as a single solid take-over, with no
                            // backdrop showing through above the status bar.
                            // A sliding modal carries its own surface instead, so the surface moves with it.
                            if isFullScreen && !slidesFromBottom {
                                Color.posSurfaceBright
                                    .edgesIgnoringSafeArea(.all)
                                    .animation(nil, value: modalManager.isPresented)
                            }
                            if isCompactBottomSheet {
                                bottomSheet(parentSize: geometry.size, bottomSafeArea: geometry.safeAreaInsets.bottom)
                            } else {
                                ZStack {
                                    modalManager.getContent()
                                        .environment(\.posModalParentSize, geometry.size)
                                        .environment(\.posModalDismissAction, { modalManager.dismiss() })
                                        .environment(\.posModalCompactStyle, activeCompactStyle)
                                        .posModalHeader(modalManager.style?.header ?? .none, dismissAction: dismissActionIfAllowed)
                                        .environment(\.posHeaderTopPadding, isFullScreen ? topPadding : nil)
                                        .posModalCardFrame(style: cardStyle,
                                                           availableSize: CGSize(width: geometry.size.width - 2 * modalPadding,
                                                                                 height: geometry.size.height - 2 * modalPadding))
                                        .accessibilityElement(children: .contain)
                                        .accessibilityAddTraits(.isModal)
                                        .background(isFullScreen ? Color.clear : Color.posSurfaceBright)
                                        .cornerRadius(isFullScreen ? 0 : POSCornerRadiusStyle.extraLarge.value)
                                        .posShadow(isFullScreen ? .none : .large,
                                                   cornerRadius: isFullScreen ? 0 : POSCornerRadiusStyle.extraLarge.value)
                                        .padding(modalPadding)
                                }
                                .frame(maxWidth: slidesFromBottom ? .infinity : nil, maxHeight: slidesFromBottom ? .infinity : nil)
                                .background(slidesFromBottom ? Color.posSurfaceBright : Color.clear, ignoresSafeAreaEdges: .all)
                                .zIndex(1)
                                // Scale the modal container in and out, fading appropriately.
                                // Unfortunately combined doesn't work on removal.
                                // The extra ZStack prevents changing modalContent from scaling and fading, but the ZIndex needs to be
                                // consistent even when animating out, which it wouldn't be if unspecified.
                                .transition(modalTransition(screenHeight: geometry.size.height
                                                            + geometry.safeAreaInsets.top
                                                            + geometry.safeAreaInsets.bottom))
                            }
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
                // Center cards across the bottom system inset; full-screen content and bottom sheets keep the safe area.
                .ignoresSafeArea(.container, edges: isFullScreen || isCompactBottomSheet ? [] : .bottom)
            }
            .animation(.easeInOut(duration: Self.animationDuration), value: modalManager.isPresented)
            .onChange(of: session.isLocked, initial: true) { _, isLocked in
                if isLocked { modalManager.dismissForLock() }
            }
            .onChange(of: modalManager.isPresented) { _, isPresented in
                if isPresented {
                    bottomSheetDragOffset = 0
                }
            }
            .posIgnoresHiddenKeyboardSafeArea()
    }
}

private extension POSRootModalViewModifier {
    /// The sliding modal moves by the full screen height, not its own frame, because its surface extends into the safe areas.
    func modalTransition(screenHeight: CGFloat) -> AnyTransition {
        guard slidesFromBottom else {
            return .scale(scale: scaleTransitionAmount).combined(with: .opacity)
        }
        return reduceMotion ? .opacity : .offset(y: screenHeight)
    }

    func bottomSheet(parentSize: CGSize, bottomSafeArea: CGFloat) -> some View {
        VStack(spacing: metrics.spacing.none) {
            Spacer(minLength: metrics.spacing.xxLarge)

            modalManager.getContent()
                .environment(\.posModalParentSize, parentSize)
                .environment(\.posModalDismissAction, { modalManager.dismiss() })
                .posModalHeader(sheetHeader, dismissAction: dismissActionIfAllowed)
                .environment(\.posModalCompactStyle, activeCompactStyle)
                .environment(\.posHeaderTopPadding, nil)
                .padding(metrics.bottomSheetContentInsets(hasHeader: sheetHeader != .none))
                // The home indicator area is already enough space under the content.
                .padding(.bottom, bottomSafeArea > 0 ? metrics.padding.none : metrics.padding.xxLarge)
                .frame(maxWidth: .infinity)
                // Not every sheet has a close button, so VoiceOver can also close it with the escape gesture.
                .accessibilityElement(children: .contain)
                .accessibilityAction(.escape, dismissInteractively)
                .overlay(alignment: .top) {
                    Capsule()
                        .fill(Color.posOnSurfaceVariantLowest)
                        .frame(width: Constants.grabberSize.width, height: Constants.grabberSize.height)
                        .padding(.top, metrics.padding.small)
                        .accessibilityElement()
                        .accessibilityLabel(Localization.grabberAccessibilityLabel)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { dismissInteractively() }
                        .accessibilityHidden(!modalManager.allowsInteractiveDismissal)
                }
            .background {
                UnevenRoundedRectangle(topLeadingRadius: POSCornerRadiusStyle.extraLarge.value,
                                       topTrailingRadius: POSCornerRadiusStyle.extraLarge.value)
                .fill(Color.posSurfaceBright)
                .ignoresSafeArea(edges: [.horizontal, .bottom])
            }
            .offset(y: bottomSheetDragOffset)
            .gesture(bottomSheetDismissGesture)
        }
        // The title arrives after the first layout, so without this it skips the slide and shows ahead of the sheet.
        .geometryGroup()
        .zIndex(1)
        .transition(.move(edge: .bottom))
    }

    var sheetHeader: POSModalHeaderStyle {
        modalManager.style?.header ?? .none
    }

    func dismissInteractively() {
        guard modalManager.allowsInteractiveDismissal else { return }
        modalManager.dismiss()
    }

    var bottomSheetDismissGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard modalManager.allowsInteractiveDismissal else { return }
                bottomSheetDragOffset = max(0, value.translation.height)
            }
            .onEnded { value in
                guard modalManager.allowsInteractiveDismissal,
                      value.translation.height > Constants.bottomSheetDismissDistance else {
                    withAnimation(.interactiveSpring()) {
                        bottomSheetDragOffset = 0
                    }
                    return
                }
                modalManager.dismiss()
            }
    }

    enum Constants {
        static let animationDuration: CGFloat = 0.25
        static let scaleTransitionAmount: CGFloat = 0.9
        static let grabberSize = CGSize(width: 36, height: 5)
        static let bottomSheetDismissDistance: CGFloat = 80
    }

    enum Localization {
        static let grabberAccessibilityLabel = NSLocalizedString(
            "pos.modal.bottomSheet.grabber.accessibilityLabel",
            value: "Close",
            comment: "Accessibility label for the grabber at the top of a POS bottom sheet on phone. Activating it closes the sheet."
        )
    }
}

extension View {
    /// This should be applied at the root Point of Sale view only. It provides the styling for all POSModals. Nothing will show with this view alone.
    /// Ensure you've injected a `POSModalManager` environment object to the view you use this on.
    ///
    /// Trigger POS modal presentation using the `posModal` modifier
    ///
    /// - Returns: a view that displays modal content over the Point of Sale, when instructed to by child views using the `posModal` modifier
    func posRootModal() -> some View {
        self.modifier(POSRootModalViewModifier())
    }
}

struct POSModalViewModifier<Item: Identifiable & Equatable, ModalContent: View>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.posAccessSession) private var session
    @State private var owner = UUID()
    let style: POSModalStyle
    @EnvironmentObject var modalManager: POSModalManager
    @EnvironmentObject var coverManager: POSFullScreenCoverManager
    @Binding var item: Item?
    let onDismiss: (() -> Void)?
    let onDismissCompleted: ((Item) -> Void)?
    let modalContent: (Item) -> ModalContent

    func body(content: Content) -> some View {
        content
            .posDismissOnLock($item, to: nil, when: session.isLocked && !style.compactStyle.preservesOnLock)
            .onChange(of: item, initial: style.compactStyle.preservesOnLock) { _, newItem in
                if let newItem {
                    present(newItem)
                } else if onDismissCompleted != nil, reduceMotion {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { dismiss() }
                } else {
                    dismiss()
                }
            }
            .onChange(of: coverManager.isPresented) { _, hasCover in
                if !hasCover, style.compactStyle.preservesOnLock, let item { present(item) }
            }
    }

    private func present(_ item: Item) {
        // Don't show a modal if a full screen overlay is presented on top
        guard !coverManager.isPresented else { return }
        let completed = onDismissCompleted.map { completion in { completion(item) } }
        modalManager.present(style: style, owner: owner, session: session, onDismiss: {
            onDismiss?()
            self.item = nil
        }, onDismissCompleted: completed) {
            modalContent(item).animation(.default, value: self.item)
        }
    }

    private func dismiss() {
        modalManager.dismiss(owner: owner)
    }
}

private enum POSModalPresence: Hashable, Identifiable {
    case presented

    var id: Self { self }
}

extension View {
    /// Shows a modal view over the Point of Sale experience.
    ///
    /// Note that the content will not be redrawn in response to changes outside of the view builder.
    /// Use the `posModal(item: content:)` modifier to work around this limitation.
    ///
    /// This will only work in a view heirarchy containing a `posRootModal` modifier.
    ///
    /// - Parameters:
    ///   - isPresented: Binding to control when the modal is shown.
    ///   - style: The card size and height in regular width, and how the modal is shown on phone.
    ///   - content: Content to show – note this will not update in response to changes outside the scope of the view builder
    /// - Returns: a modified view which can show the modal content specified, when applicable.
    func posModal<ModalContent: View>(isPresented: Binding<Bool>,
                                      style: POSModalStyle,
                                      onDismiss: (() -> Void)? = nil,
                                      @ViewBuilder content: @escaping () -> ModalContent) -> some View {
        let item = Binding<POSModalPresence?>(get: {
            isPresented.wrappedValue ? .presented : nil
        }, set: {
            isPresented.wrappedValue = $0 != nil
        })
        return posModal(item: item, style: style, onDismiss: onDismiss) { _ in content() }
    }

    /// Shows a modal view over the Point of Sale experience.
    ///
    /// The content will update when the item changes.
    ///
    /// This will only work in a view heirarchy containing a `posRootModal` modifier.
    ///
    /// - Parameters:
    ///   - item: Binding to control when the modal is shown. When non-nil, the item is used to build the content.
    ///   - style: The card size and height in regular width, and how the modal is shown on phone.
    ///   - content: Content to show
    /// - Returns: a modified view which can show the modal content specified, when applicable.
    func posModal<Item: Identifiable & Equatable, ModalContent: View>(
        item: Binding<Item?>,
        style: POSModalStyle,
        onDismiss: (() -> Void)? = nil,
        onDismissCompleted: ((Item) -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> ModalContent) -> some View {
        self.modifier(
            POSModalViewModifier(style: style,
                                 item: item,
                                 onDismiss: onDismiss,
                                 onDismissCompleted: onDismissCompleted,
                                 modalContent: content))
    }
}

struct POSInteractiveDismissModifier: ViewModifier {
    @EnvironmentObject var modalManager: POSModalManager

    let disabled: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: disabled) { _, newValue in
                modalManager.setInteractiveDismissal(!newValue)
            }
            .onAppear {
                modalManager.setInteractiveDismissal(!disabled)
            }
    }
}

extension View {
    /// Prevents a POS Modal from being dismissed by tapping on the background.
    func posInteractiveDismissDisabled(_ disabled: Bool = true) -> some View {
        self.modifier(POSInteractiveDismissModifier(disabled: disabled))
    }
}

struct POSModalFullScreenModifier: ViewModifier {
    @EnvironmentObject var modalManager: POSModalManager

    let enabled: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: enabled) { _, newValue in
                modalManager.setFullScreen(newValue)
            }
            .onAppear {
                modalManager.setFullScreen(enabled)
            }
            .onDisappear {
                modalManager.setFullScreen(false)
            }
    }
}

extension View {
    func posModalFullScreen(_ enabled: Bool = true) -> some View {
        self.modifier(POSModalFullScreenModifier(enabled: enabled))
    }
}

// MARK: - POS Modal Parent Size Environment

/// Environment key for the space available to POS modals, measured by `POSRootModalViewModifier`
struct POSModalParentSizeKey: EnvironmentKey {
    /// `.zero` means not measured. `POSRootModalViewModifier` injects the measured size into every presented modal, and
    /// previews inject `POSPreviewHelpers.modalParentSize`.
    static let defaultValue: CGSize = .zero
}

extension EnvironmentValues {
    /// The current screen size available to the POS modal
    var posModalParentSize: CGSize {
        get { self[POSModalParentSizeKey.self] }
        set { self[POSModalParentSizeKey.self] = newValue }
    }
}

// MARK: - POS Modal Compact Style Environment

private struct POSModalCompactStyleKey: EnvironmentKey {
    static let defaultValue: POSModalCompactStyle? = nil
}

extension EnvironmentValues {
    var posModalCompactStyle: POSModalCompactStyle? {
        get { self[POSModalCompactStyleKey.self] }
        set { self[POSModalCompactStyleKey.self] = newValue }
    }

    var isPOSModalFullScreenFlow: Bool {
        guard case .fullScreen = posModalCompactStyle else {
            return false
        }
        return true
    }
}

// MARK: - POS Modal Dismiss Action Environment

/// Environment key providing a direct dismiss action for POS modal content.
///
/// When modal content is inside a `NavigationStack` destination (e.g. the bookings refund flow),
/// parent view re-renders can disrupt `onChange(of:)` tracking on the pushed view, preventing
/// the binding-based dismiss path in `POSModalViewModifier` from firing.
/// This environment action provides a reliable alternative that calls `POSModalManager.dismiss()` directly.
struct POSModalDismissActionKey: EnvironmentKey {
    static var defaultValue: (() -> Void)? { nil }
}

extension EnvironmentValues {
    /// A closure that directly dismisses the current POS modal.
    var posModalDismissAction: (() -> Void)? {
        get { self[POSModalDismissActionKey.self] }
        set { self[POSModalDismissActionKey.self] = newValue }
    }
}

// MARK: - Previews for testing popular modals

#if DEBUG
#Preview("Card Present Alert") {
    @Previewable @StateObject var modalManager = POSModalManager()
    @Previewable @StateObject var coverManager = POSFullScreenCoverManager()
    @Previewable @State var showModal = false

    return VStack(spacing: POSMetrics.regular.spacing.none) {
        Color.blue
            .ignoresSafeArea(.all)
        .onAppear {
            showModal = true
        }
    }
    .posModal(isPresented: $showModal, style: .cardReaderConnection) {
        PointOfSaleCardPresentPaymentAlert(alertType: .connectionSuccess(
            viewModel: PointOfSaleCardPresentPaymentConnectionSuccessAlertViewModel(doneAction: {
            })
        ))
    }
    .posRootModal()
    .environmentObject(modalManager)
    .environmentObject(coverManager)
}

#Preview("Barcode Scanner Setup") {
    @Previewable @StateObject var modalManager = POSModalManager()
    @Previewable @StateObject var coverManager = POSFullScreenCoverManager()
    @Previewable @State var showModal = false

    return VStack(spacing: POSMetrics.regular.spacing.none) {
        Color.blue
            .ignoresSafeArea(.all)
        .onAppear {
            showModal = true
        }
    }
    .posModal(isPresented: $showModal, style: .barcodeScannerSetup) {
        POSBarcodeScannerSetup(isPresented: $showModal, analytics: EmptyPOSAnalytics())
    }
    .posRootModal()
    .environmentObject(modalManager)
    .environmentObject(coverManager)
}
#endif

extension POSMetrics {
    /// The top inset is measured from the top edge of the sheet, so the title clears the grabber.
    func bottomSheetContentInsets(hasHeader: Bool) -> EdgeInsets {
        EdgeInsets(top: hasHeader ? padding.xxLarge : padding.xxLarge + padding.large,
                   leading: padding.xxLarge,
                   bottom: padding.none,
                   trailing: padding.xxLarge)
    }
}
