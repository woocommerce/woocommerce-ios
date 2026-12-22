import SwiftUI

/// Configuration for the back button in the header.
struct POSPageHeaderBackButtonConfiguration {
    enum State {
        case enabled
        case shimmering
        case disabled
    }

    let state: State
    let action: () -> Void
    let buttonIcon: String?
    let accessibilityIdentifier: String?
    let accessibilityLabel: String?

    init(state: State,
         action: @escaping () -> Void,
         buttonIcon: String? = nil,
         accessibilityIdentifier: String? = nil,
         accessibilityLabel: String? = nil) {
        self.state = state
        self.action = action
        self.buttonIcon = buttonIcon
        self.accessibilityIdentifier = accessibilityIdentifier
        self.accessibilityLabel = accessibilityLabel
    }
}

struct POSPageHeaderItem: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String?
    let isSelected: Bool
    /// Omit for static titles. A loading state reserves room for the spinner even when idle.
    let isLoading: Bool?
    let action: (() -> Void)?

    init(title: String, subtitle: String? = nil, isSelected: Bool, isLoading: Bool? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.isSelected = isSelected
        self.isLoading = isLoading
        self.action = action
    }
}

/// A header view for POS pages.
/// A single title moves below the controls if it cannot fit inline at 80% size.
/// Use `subtitle` or `bottomContent` for information below that row; callers need no row-height adjustments.
/// Design ref: 1qcjzXitBHU7xPnpCOWnNM-fi-450_24951
struct POSPageHeaderView<LeadingContent: View, TrailingContent: View, BottomContent: View>: View {
    private let items: [POSPageHeaderItem]
    private let backButtonConfiguration: POSPageHeaderBackButtonConfiguration?
    private let leadingContent: LeadingContent
    private let trailingContent: TrailingContent
    private let bottomContent: BottomContent
    @Environment(\.posHeaderBackButtonConfiguration) private var environmentBackButtonConfiguration
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.posHeaderTopPadding) private var topPadding
    @Environment(\.posLayoutScale) private var layoutScale
    @Environment(\.posMetrics) private var metrics
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var effectiveBackButtonConfiguration: POSPageHeaderBackButtonConfiguration? {
        environmentBackButtonConfiguration ?? backButtonConfiguration
    }

    private var hStackAlignment: VerticalAlignment {
        if horizontalSizeClass == .compact {
            return .top
        }
        return items.first?.subtitle == nil ? .center: .firstTextBaseline
    }

    private var showsBackButton: Bool {
        effectiveBackButtonConfiguration != nil
    }

    private var hasNavigationControls: Bool {
        showsBackButton || LeadingContent.self != EmptyView.self || TrailingContent.self != EmptyView.self
    }

    private var navigationRowMinHeight: CGFloat? {
        horizontalSizeClass == .compact ? POSHeaderLayoutConstants.minHeight : nil
    }

    /// Whether the header shows more than one title for the merchant to switch between,
    /// as the Products / Coupons header does. A single title is a plain heading.
    private var hasSelectableTitles: Bool {
        items.count > 1
    }

    init(
        title: String,
        subtitle: String? = nil,
        isLoading: Bool? = nil,
        backButtonConfiguration: POSPageHeaderBackButtonConfiguration? = nil,
        @ViewBuilder leadingContent: () -> LeadingContent = { EmptyView() },
        @ViewBuilder trailingContent: () -> TrailingContent = { EmptyView() },
        @ViewBuilder bottomContent: () -> BottomContent = { EmptyView() }
    ) {
        self.items = [.init(title: title, subtitle: subtitle, isSelected: true, isLoading: isLoading)]
        self.backButtonConfiguration = backButtonConfiguration
        self.leadingContent = leadingContent()
        self.trailingContent = trailingContent()
        self.bottomContent = bottomContent()
    }

    init(
        items: [POSPageHeaderItem],
        backButtonConfiguration: POSPageHeaderBackButtonConfiguration? = nil,
        @ViewBuilder leadingContent: () -> LeadingContent = { EmptyView() },
        @ViewBuilder trailingContent: () -> TrailingContent = { EmptyView() },
        @ViewBuilder bottomContent: () -> BottomContent = { EmptyView() }
    ) {
        self.items = items
        self.backButtonConfiguration = backButtonConfiguration
        self.leadingContent = leadingContent()
        self.trailingContent = trailingContent()
        self.bottomContent = bottomContent()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if items.count == 1, items[0].title.isNotEmpty, hasNavigationControls {
                ViewThatFits(in: .horizontal) {
                    navigationRow { itemsRow() }
                    navigationRow { itemsRow(titleFont: titleFont(size: titleSize * 0.9)) }
                    navigationRow { itemsRow(titleFont: titleFont(size: titleSize * 0.8)) }

                    VStack(alignment: .leading, spacing: metrics.spacing.small) {
                        navigationRow { backButton }
                        itemsRow(includeBackButton: false)
                    }
                }
            } else {
                navigationRow { itemsContent }
            }

            bottomContent
        }
        .frame(minHeight: POSHeaderLayoutConstants.minHeight)
        .posContentPadding(.horizontal, metrics.padding.medium)
        .padding(.top, topPadding ?? (horizontalSizeClass == .compact ? metrics.padding.medium : metrics.padding.large))
        .padding(.bottom, metrics.padding.large)
    }

    private func navigationRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: hStackAlignment, spacing: metrics.spacing.medium) {
            leadingContent

            content()

            if items.isNotEmpty {
                Spacer(minLength: 0)
            }

            trailingContent
                .frame(minHeight: navigationRowMinHeight)
        }
    }

    /// Try full-size tabs, then smaller tabs, before allowing horizontal scrolling.
    @ViewBuilder
    private var itemsContent: some View {
        if hasSelectableTitles {
            ViewThatFits(in: .horizontal) {
                itemsRow()

                itemsRow(titleFont: titleFont(size: titleSize * 0.9))

                itemsRow(titleFont: titleFont(size: titleSize * 0.85))

                POSHeaderScrollableTitles {
                    itemsRow(titleFont: titleFont(size: titleSize * 0.85))
                }
            }
        } else if shouldShowItemsContent {
            itemsRow()
        }
    }

    private var titleSize: CGFloat {
        POSFontStyle.posHeadingBold.baseSize(for: layoutScale)
    }

    private func titleFont(size: CGFloat) -> Font {
        let category = UIContentSizeCategory(min(dynamicTypeSize, POSHeaderLayoutConstants.maximumDynamicTypeSize))
        return POSFontStyle.posHeadingBold.font(baseSize: size, maximumContentSizeCategory: category)
    }

    private func itemsRow(titleFont: Font? = nil, includeBackButton: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
            HStack(alignment: hStackAlignment, spacing: metrics.spacing.medium) {
                if includeBackButton && showsBackButton {
                    backButton
                        .frame(minHeight: navigationRowMinHeight)
                }
                ForEach(0..<items.count, id: \.self) { index in
                    VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
                        HStack(spacing: metrics.spacing.small) {
                            if items[index].title.isNotEmpty {
                                Button(action: {
                                    items[index].action?()
                                }) {
                                    titleText(items[index].title, isSelected: items[index].isSelected, font: titleFont)
                                }
                                .disabled(items[index].isSelected)
                                .accessibilityElement()
                                .accessibilityAddTraits(items.count == 1 ? .isHeader : [.isHeader, .isButton])
                                .accessibilityLabel(items[index].title)
                            }

                            if let isLoading = items[index].isLoading {
                                if isLoading {
                                    ProgressView()
                                        .progressViewStyle(POSProgressViewStyle(size: Constants.spinnerSize, lineWidth: 4))
                                        .transition(.opacity.combined(with: .scale))
                                } else {
                                    Color.clear.frame(width: Constants.spinnerSize, height: Constants.spinnerSize)
                                }
                            }
                        }
                        // Keep subtitles below the navigation row instead of moving its title and back button.
                        .frame(minHeight: navigationRowMinHeight)

                        if let subtitle = items[index].subtitle {
                            subtitleText(subtitle)
                        }
                    }
                }
            }
        }
    }

    private func titleText(_ title: String, isSelected: Bool, font: Font?) -> some View {
        titleLabel(title, font: font)
            .multilineTextAlignment(.leading)
            .lineLimit(1)
            // Long translations can still need scaling with the full row available.
            .minimumScaleFactor(hasSelectableTitles ? 1 : 0.4)
            .allowsTightening(!hasSelectableTitles)
            .fixedSize(horizontal: hasSelectableTitles, vertical: false)
            .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
            .foregroundColor(isSelected ? .posOnSurface : .posOnSurfaceVariantLowest)
    }

    @ViewBuilder
    private func titleLabel(_ title: String, font: Font?) -> some View {
        if let font {
            Text(title).font(font)
        } else {
            Text(title).font(.posHeadingBold)
        }
    }

    private func subtitleText(_ subtitle: String) -> some View {
        Text(subtitle)
            .font(.posBodyLargeRegular())
            // Follows the title: without the scroll fallback a single-title header would
            // otherwise clip a long subtitle, such as the date and email on order details.
            .lineLimit(hasSelectableTitles ? 1 : Constants.subtitleLineLimit)
            .fixedSize(horizontal: hasSelectableTitles, vertical: false)
            .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
            .foregroundColor(.posOnSurface)
    }

    private var shouldShowItemsContent: Bool {
        items.isNotEmpty || showsBackButton
    }

    @ViewBuilder
    private var backButton: some View {
        if let configuration = effectiveBackButtonConfiguration {
            POSPageHeaderBackButton(configuration: configuration)
        }
    }
}

private struct POSHeaderScrollableTitles<Content: View>: View {
    @Environment(\.posMetrics) private var metrics
    @State private var clippedEdges: Edge.Set = []
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content
        }
        .onScrollGeometryChange(for: Edge.Set.self) { geometry in
            var edges: Edge.Set = []
            if geometry.visibleRect.minX > 1 {
                edges.insert(.leading)
            }
            if geometry.visibleRect.maxX < geometry.contentSize.width - 1 {
                edges.insert(.trailing)
            }
            return edges
        } action: { _, edges in
            clippedEdges = edges
        }
        .mask {
            GeometryReader { geometry in
                let fade = min(metrics.spacing.medium / max(geometry.size.width, 1), 0.5)
                LinearGradient(stops: [
                    .init(color: clippedEdges.contains(.leading) ? .clear : .black, location: 0),
                    .init(color: .black, location: fade),
                    .init(color: .black, location: 1 - fade),
                    .init(color: clippedEdges.contains(.trailing) ? .clear : .black, location: 1)
                ], startPoint: UnitPoint(x: 0, y: 0.5), endPoint: UnitPoint(x: 1, y: 0.5))
            }
        }
    }
}

private enum Constants {
    static let subtitleLineLimit: Int = 2
    static let spinnerSize: CGFloat = 16
}

struct POSHeaderBackButtonConfigurationKey: EnvironmentKey {
    static var defaultValue: POSPageHeaderBackButtonConfiguration? { nil }
}

struct POSHeaderBackButtonIconKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

struct POSHeaderBackButtonPaddingKey: EnvironmentKey {
    /// Icon container is 48x48, chevron icon width is 24px. Therefore, adding a horizontal padding (48-24)/2 = 12.
    static let defaultValue: CGFloat = POSMetrics.regular.padding.large / 2
}

extension EnvironmentValues {
    var posHeaderBackButtonConfiguration: POSPageHeaderBackButtonConfiguration? {
        get { self[POSHeaderBackButtonConfigurationKey.self] }
        set { self[POSHeaderBackButtonConfigurationKey.self] = newValue }
    }

    var posHeaderBackButtonIcon: String? {
        get { self[POSHeaderBackButtonIconKey.self] }
        set { self[POSHeaderBackButtonIconKey.self] = newValue }
    }

    var posHeaderBackButtonPadding: CGFloat {
        get { self[POSHeaderBackButtonPaddingKey.self] }
        set { self[POSHeaderBackButtonPaddingKey.self] = newValue }
    }
}

// MARK: - View Extensions for Easy Usage

extension View {
    /// Sets the back button icon for all POSPageHeaderView instances in the view hierarchy.
    /// - Parameter systemName: The system name for the back button icon (e.g., "xmark")
    /// - Returns: A view with the icon environment value set
    func posHeaderBackButtonIcon(systemName: String) -> some View {
        environment(\.posHeaderBackButtonIcon, systemName)
    }

    /// Sets the back button horizontal padding for all POSPageHeaderView instances in the view hierarchy.
    /// - Parameter padding: The horizontal padding value
    /// - Returns: A view with the padding environment value set
    func posHeaderBackButtonPadding(_ padding: CGFloat) -> some View {
        environment(\.posHeaderBackButtonPadding, padding)
    }
}

// MARK: - Previews

#Preview {
    @Previewable @State var isProductsSelected: Bool = true

    VStack(spacing: POSMetrics.regular.spacing.large) {
        // Header without back button.
        POSPageHeaderView(
            title: "Products",
            trailingContent: {
                Button(action: {}) {
                    Text(Image(systemName: "info.circle"))
                        .font(.posButtonSymbolLarge)
                }
                .foregroundColor(.posOnSurface)
            })

        // Basic header with back button.
        POSPageHeaderView(
            title: "Variation",
            backButtonConfiguration: .init(state: .enabled, action: {})
        )

        // Header with shimmering back button.
        POSPageHeaderView(
            title: "Cart",
            backButtonConfiguration: .init(state: .shimmering, action: {})
        )

        // Header with trailing content.
        POSPageHeaderView(
            title: "Products",
            backButtonConfiguration: .init(state: .enabled, action: {}),
            trailingContent: {
                HStack(spacing: POSMetrics.regular.spacing.medium) {
                    Button(action: {}) {
                        Text(Image(systemName: "info.circle"))
                            .font(.posButtonSymbolLarge)
                    }
                    .foregroundColor(.posOnSurface)

                    Button(action: {}) {
                        Text(Image(systemName: "trash"))
                            .font(.posButtonSymbolLarge)
                    }
                    .foregroundColor(.posOnSurface)
                }
            })

        // Header with subtitle.
        POSPageHeaderView(
            title: "Cash payment",
            subtitle: "Total: $100.00",
            backButtonConfiguration: .init(state: .enabled, action: {})
        )

        // Header with loading indicator.
        POSPageHeaderView(
            title: "Orders",
            isLoading: true,
            backButtonConfiguration: .init(state: .enabled, action: {})
        )

        // Header with subtitle and disabled back button.
        POSPageHeaderView(
            title: "Cash payment",
            subtitle: "Total: $100.00",
            backButtonConfiguration: .init(state: .disabled, action: {})
        )

        // Header with everything.
        POSPageHeaderView(
            title: "Title",
            subtitle: "Subtitle",
            backButtonConfiguration: .init(state: .enabled, action: {}),
            trailingContent: {
                Button(action: {}) {
                    Text(Image(systemName: "info.circle"))
                        .font(.posButtonSymbolLarge)
                }
                .foregroundColor(.posOnSurface)
            },
            bottomContent: {
                Text("Bottom content")
            })

        // Header with two items and trailing content.
        POSPageHeaderView(
            items: [
                .init(title: "Products", isSelected: isProductsSelected) { isProductsSelected.toggle() },
                .init(title: "Coupons", isSelected: !isProductsSelected) { isProductsSelected.toggle() }
            ],
            trailingContent: {
                HStack(spacing: POSMetrics.regular.spacing.medium) {
                    Button(action: {}) {
                        Text(Image(systemName: "plus"))
                            .font(.posButtonSymbolLarge)
                    }
                    .foregroundColor(.posOnSurface)

                    Button(action: {}) {
                        Text(Image(systemName: "magnifyingglass"))
                            .font(.posButtonSymbolLarge)
                    }
                    .foregroundColor(.posOnSurface)
                }
            })

        // Header with bottom content.
        POSPageHeaderView(
            title: "Order Details",
            subtitle: "Created: 2024-01-01 • customer@example.com",
            backButtonConfiguration: .init(state: .enabled, action: {}),
            trailingContent: {
                Text("Completed")
                    .font(.posBodySmallRegular())
                    .foregroundStyle(Color.posSuccess)
                    .padding(.horizontal, POSMetrics.regular.padding.small)
                    .padding(.vertical, POSMetrics.regular.padding.xSmall)
                    .background(Color.posSuccess.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            },
            bottomContent: {
                HStack {
                    Button("Print Receipt") {}
                        .buttonStyle(POSOutlinedButtonStyle(size: .extraSmall))
                    Spacer()
                    Button("Refund") {}
                        .buttonStyle(POSFilledButtonStyle(size: .extraSmall))
                }
                .padding(.horizontal, POSMetrics.regular.padding.medium)
                .padding(.top, POSMetrics.regular.spacing.medium)
            }
        )
    }
    .background(Color.posSurface)
}

private struct POSHeaderTopPaddingKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    var posHeaderTopPadding: CGFloat? {
        get { self[POSHeaderTopPaddingKey.self] }
        set { self[POSHeaderTopPaddingKey.self] = newValue }
    }
}
