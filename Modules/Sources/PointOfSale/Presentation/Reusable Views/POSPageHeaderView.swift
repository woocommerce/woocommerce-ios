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
    let isLoading: Bool
    let action: (() -> Void)?

    init(title: String, subtitle: String? = nil, isSelected: Bool, isLoading: Bool = false, action: (() -> Void)? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.isSelected = isSelected
        self.isLoading = isLoading
        self.action = action
    }
}

/// A header view for POS pages.
/// Compact headers keep the back button, title, and actions in one navigation row.
/// Use `subtitle` or `bottomContent` for information below that row; callers need no row-height adjustments.
/// Design ref: 1qcjzXitBHU7xPnpCOWnNM-fi-450_24951
struct POSPageHeaderView<LeadingContent: View, TrailingContent: View, BottomContent: View>: View {
    private let items: [POSPageHeaderItem]
    private let backButtonConfiguration: POSPageHeaderBackButtonConfiguration?
    private let keepsTitleWhole: Bool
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

    private var navigationRowMinHeight: CGFloat? {
        horizontalSizeClass == .compact ? POSHeaderLayoutConstants.minHeight : nil
    }

    /// Whether the header shows more than one title for the merchant to switch between,
    /// as the Products / Coupons header does. A single title is a plain heading.
    private var hasSelectableTitles: Bool {
        items.count > 1
    }

    private var keepsSingleWordTitleWhole: Bool {
        keepsTitleWhole && items.count == 1 && items.allSatisfy { $0.subtitle == nil && $0.title.isSingleWord }
    }

    private var minimumInlineTitleScale: CGFloat {
        guard dynamicTypeSize > .large else {
            return Constants.minimumTitleScale
        }
        let category = UIContentSizeCategory(min(dynamicTypeSize, POSHeaderLayoutConstants.maximumDynamicTypeSize))
        return titleSize / POSFontStyle.posHeadingBold.effectiveFontSize(for: layoutScale, contentSizeCategory: category)
    }

    init(
        title: String,
        subtitle: String? = nil,
        isLoading: Bool = false,
        backButtonConfiguration: POSPageHeaderBackButtonConfiguration? = nil,
        @ViewBuilder leadingContent: () -> LeadingContent = { EmptyView() },
        @ViewBuilder trailingContent: () -> TrailingContent = { EmptyView() },
        @ViewBuilder bottomContent: () -> BottomContent = { EmptyView() }
    ) {
        self.items = [.init(title: title, subtitle: subtitle, isSelected: true, isLoading: isLoading)]
        self.backButtonConfiguration = backButtonConfiguration
        self.keepsTitleWhole = false
        self.leadingContent = leadingContent()
        self.trailingContent = trailingContent()
        self.bottomContent = bottomContent()
    }

    init(
        items: [POSPageHeaderItem],
        backButtonConfiguration: POSPageHeaderBackButtonConfiguration? = nil,
        keepsTitleWhole: Bool = false,
        @ViewBuilder leadingContent: () -> LeadingContent = { EmptyView() },
        @ViewBuilder trailingContent: () -> TrailingContent = { EmptyView() },
        @ViewBuilder bottomContent: () -> BottomContent = { EmptyView() }
    ) {
        self.items = items
        self.backButtonConfiguration = backButtonConfiguration
        self.keepsTitleWhole = keepsTitleWhole
        self.leadingContent = leadingContent()
        self.trailingContent = trailingContent()
        self.bottomContent = bottomContent()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            navigationRow

            bottomContent
        }
        .frame(minHeight: POSHeaderLayoutConstants.minHeight)
        .posContentPadding(.horizontal, metrics.padding.medium)
        .padding(.top, topPadding ?? (horizontalSizeClass == .compact ? metrics.padding.medium : metrics.padding.large))
        .padding(.bottom, metrics.padding.large)
    }

    private var navigationRow: some View {
        POSHeaderRowLayout(
            alignment: hStackAlignment,
            spacing: metrics.spacing.medium,
            rowSpacing: metrics.spacing.small,
            minimumInlineTitleScale: keepsSingleWordTitleWhole ? minimumInlineTitleScale : nil,
            titleTrailingInset: metrics.spacing.small + Constants.loadingIndicatorSize
        ) {
            leadingContent

            if keepsTitleWhole && showsBackButton {
                backButton
                    .frame(minHeight: navigationRowMinHeight)
            }

            if shouldShowItemsContent {
                itemsContent
                    .layoutValue(key: POSHeaderTitleLayoutKey.self, value: true)
            }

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
        } else {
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

    private func itemsRow(titleFont: Font? = nil) -> some View {
        VStack(alignment: .leading, spacing: metrics.spacing.xSmall) {
            HStack(alignment: hStackAlignment, spacing: metrics.spacing.medium) {
                if !keepsTitleWhole && showsBackButton {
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
                                .overlay(alignment: .trailing) {
                                    if keepsTitleWhole && items[index].isLoading {
                                        loadingIndicator
                                            .padding(.leading, metrics.spacing.small)
                                            .fixedSize()
                                            .frame(width: 0, alignment: .leading)
                                    }
                                }
                            }

                            if items[index].isLoading && !keepsTitleWhole {
                                loadingIndicator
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

    private var loadingIndicator: some View {
        ProgressView()
            .progressViewStyle(POSProgressViewStyle(size: Constants.loadingIndicatorSize, lineWidth: 4))
            .transition(.opacity.combined(with: .scale))
    }

    private func titleText(_ title: String, isSelected: Bool, font: Font?) -> some View {
        titleLabel(title, font: font)
            .multilineTextAlignment(.leading)
            // Single titles can shrink by up to 20% and wrap to two lines, unless they are kept whole;
            // selectable titles keep their natural width for the horizontal scroll fallback.
            .lineLimit(hasSelectableTitles || keepsSingleWordTitleWhole ? 1 : 2)
            .minimumScaleFactor(titleScaleFactor)
            .allowsTightening(!hasSelectableTitles)
            .fixedSize(horizontal: hasSelectableTitles, vertical: false)
            .dynamicTypeSize(...POSHeaderLayoutConstants.maximumDynamicTypeSize)
            .foregroundColor(isSelected ? .posOnSurface : .posOnSurfaceVariantLowest)
    }

    private var titleScaleFactor: CGFloat {
        if hasSelectableTitles {
            return 1
        }
        return keepsSingleWordTitleWhole ? Constants.minimumSingleWordTitleScale : Constants.minimumTitleScale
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
        items.isNotEmpty || (showsBackButton && !keepsTitleWhole)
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

private struct POSHeaderTitleLayoutKey: LayoutValueKey {
    static let defaultValue = false
}

private struct POSHeaderRowLayout: Layout {
    let alignment: VerticalAlignment
    let spacing: CGFloat
    let rowSpacing: CGFloat
    let minimumInlineTitleScale: CGFloat?
    let titleTrailingInset: CGFloat

    static var layoutProperties: LayoutProperties {
        var properties = LayoutProperties()
        properties.stackOrientation = .horizontal
        return properties
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        guard let width = proposal.width, let rows = stackedRows(width: width, subviews: subviews) else {
            return rowSize(proposal: proposal, subviews: subviews)
        }
        let controlsSize = rowSize(proposal: .init(width: width, height: nil), subviews: rows.controls)
        let titleSize = rows.title.sizeThatFits(titleProposal(width: width))
        return CGSize(width: max(controlsSize.width, titleSize.width), height: controlsSize.height + rowSpacing + titleSize.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard let rows = stackedRows(width: bounds.width, subviews: subviews) else {
            return placeRow(in: bounds, proposal: proposal, subviews: subviews)
        }
        let controlsProposal = ProposedViewSize(width: bounds.width, height: nil)
        let controlsHeight = rowSize(proposal: controlsProposal, subviews: rows.controls).height
        placeRow(in: CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: controlsHeight),
                 proposal: controlsProposal,
                 subviews: rows.controls)
        rows.title.place(at: CGPoint(x: bounds.minX, y: bounds.minY + controlsHeight + rowSpacing),
                         proposal: titleProposal(width: bounds.width))
    }

    private func titleProposal(width: CGFloat) -> ProposedViewSize {
        ProposedViewSize(width: max(width - titleTrailingInset, 0), height: nil)
    }

    private func stackedRows(width: CGFloat, subviews: Subviews) -> (title: LayoutSubview, controls: Subviews)? {
        guard let minimumInlineTitleScale,
              let titleIndex = subviews.firstIndex(where: { $0[POSHeaderTitleLayoutKey.self] }) else {
            return nil
        }
        let title = subviews[titleIndex]
        let controls = subviews[subviews.indices.filter { $0 != titleIndex }]
        let controlsWidth = controls.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width }
        let inlineWidth = controlsWidth + spacing * CGFloat(subviews.count - 1)
            + title.sizeThatFits(.unspecified).width * minimumInlineTitleScale
        return controlsWidth > 0 && inlineWidth > width ? (title, controls) : nil
    }

    private func rowSize(proposal: ProposedViewSize, subviews: Subviews) -> CGSize {
        let row = AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        var cache = row.makeCache(subviews: subviews)
        return row.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
    }

    private func placeRow(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews) {
        let row = AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        var cache = row.makeCache(subviews: subviews)
        row.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
    }
}

private enum Constants {
    static let subtitleLineLimit: Int = 2
    static let loadingIndicatorSize: CGFloat = 16
    static let minimumTitleScale: CGFloat = 0.8
    static let minimumSingleWordTitleScale: CGFloat = 0.35
}

private extension String {
    var isSingleWord: Bool {
        var wordCount = 0
        enumerateSubstrings(in: startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, stop in
            wordCount += 1
            stop = wordCount > 1
        }
        return wordCount == 1
    }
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
