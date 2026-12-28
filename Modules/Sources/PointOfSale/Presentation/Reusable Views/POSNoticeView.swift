import SwiftUI

/// A reusable notice view component that displays information with an icon, title, optional dismiss button, and optional content view.
/// Design refs: 1qcjzXitBHU7xPnpCOWnNM-fi-67_18935, 1qcjzXitBHU7xPnpCOWnNM-fi-67_18939
struct POSNoticeView<Content: View>: View {
    @Environment(\.posMetrics) private var metrics
    enum Style {
        case neutral
        case alertLowest

        var backgroundColor: Color {
            switch self {
            case .neutral:
                Color.posSurfaceBright
            case .alertLowest:
                Color.posAlertLowest
            }
        }

        var foregroundColor: Color {
            switch self {
            case .neutral:
                Color.posOnSurface
            case .alertLowest:
                Color.posOnAlertLowest
            }
        }

        var dismissIconColor: Color {
            switch self {
            case .neutral:
                Color.posOnSurfaceVariantLowest
            case .alertLowest:
                Color.posOnAlertLowest
            }
        }
    }

    private let title: String
    private let icon: Image
    private let style: Style
    private let onDismiss: (() -> Void)?
    private let onTap: (() -> Void)?
    private let content: Content?

    /// Set from the notice's own width, so a notice in a narrow pane is stacked on any device.
    @State private var isStacked = false

    init(
        title: String,
        icon: Image,
        style: Style = .neutral,
        onDismiss: (() -> Void)? = nil,
        onTap: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content? = { nil }
    ) {
        self.title = title
        self.icon = icon
        self.style = style
        self.onDismiss = onDismiss
        self.onTap = onTap
        self.content = content()
    }

    var body: some View {
        Group {
            if isStacked {
                // Narrow: the title gets the card's full width instead of the space between the icon and the X.
                VStack(alignment: .leading, spacing: metrics.spacing.small) {
                    HStack(alignment: .center, spacing: metrics.spacing.none) {
                        iconView
                        Spacer(minLength: metrics.spacing.medium)
                        dismissButton
                    }
                    textContent
                }
            } else {
                HStack(alignment: .center, spacing: metrics.padding.medium) {
                    VStack(spacing: metrics.spacing.none) {
                        Spacer()
                        iconView
                            .padding(.horizontal, metrics.padding.small)
                        Spacer()
                    }
                    textContent

                    if onDismiss != nil {
                        VStack(spacing: metrics.spacing.none) {
                            dismissButton
                            Spacer()
                        }
                    }
                }
            }
        }
        .foregroundColor(style.foregroundColor)
        .padding(metrics.padding.medium)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: Bool.self, of: { $0.size.width < Constants.stackedWidthThreshold }) { isStacked = $0 }
        .fixedSize(horizontal: false, vertical: true)
        .background(style.backgroundColor)
        .cornerRadius(Constants.cornerRadius)
        .posShadow(.medium, cornerRadius: Constants.cornerRadius)
        .if(onTap != nil) { view in
            view
                .accessibilityAddTraits(.isButton)
                .onTapGesture {
                    onTap?()
                }
        }
    }
}

private extension POSNoticeView {
    var iconView: some View {
        Text(icon.resizable())
            .font(.posButtonSymbolLarge)
            .foregroundColor(style.foregroundColor)
            .accessibilityHidden(true)
    }

    var textContent: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.small) {
            Text(title)
                .font(Constants.titleFont)
                .accessibilityAddTraits(.isHeader)
            if let content {
                content
                    .font(Constants.contentFont)
                    .lineSpacing(metrics.spacing.xSmall)
                    .accessibilityElement(children: .combine)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    var dismissButton: some View {
        if let onDismiss {
            Button(
                action: onDismiss,
                label: {
                    Text(Image(systemName: "xmark"))
                        .font(.posButtonSymbolSmall)
                        .foregroundColor(style.dismissIconColor)
                        .accessibilityLabel(Localization.dismissAccessibilityLabel)
                }
            )
            .buttonStyle(.posPlain)
            .padding(Constants.dismissIconPadding)
        }
    }
}

// MARK: - Constants

private enum Constants {
    static let titleFont: POSFontStyle = .posBodyLargeBold
    /// Below this, a title between the icon and the X wraps one or two words per line.
    static let stackedWidthThreshold: CGFloat = 360
    static let contentFont: POSFontStyle = .posBodySmallRegular()
    static let cornerRadius: CGFloat = POSCornerRadiusStyle.medium.value
    static let dismissIconPadding: CGFloat = 6
}

private enum Localization {
    static let dismissAccessibilityLabel = NSLocalizedString(
        "pos.noticeView.dismiss.button.accessibiltyLabel",
        value: "Dismiss",
        comment: "Accessibility label for button to dismiss a notice banner"
    )
}

#Preview("With all options") {
    POSNoticeView(
        title: "Example Notice",
        icon: Image(systemName: "exclamationmark.triangle"),
        onDismiss: {},
        onTap: {}
    ) {
        VStack(alignment: .leading, spacing: POSMetrics.regular.spacing.xSmall) {
            Text("This is a subtitle that explains more about the notice.")
            Text("Here's a hint about what to do next. Learn More")
                .font(.posBodySmallBold())
                .foregroundColor(Color.posPrimary)
        }
    }
    .posPadding(\.medium)
}

#Preview("Without dismiss") {
    POSNoticeView(
        title: "Example Notice",
        icon: Image(systemName: "bell"),
        onTap: {}
    ) {
        VStack(alignment: .leading, spacing: POSMetrics.regular.spacing.xSmall) {
            Text("This is a subtitle that explains more about the notice.")
            Text("Here's a hint about what to do next. Learn More")
                .font(.posBodySmallBold())
                .foregroundColor(Color.posPrimary)
        }
    }
    .posPadding(\.medium)
}

#Preview("Narrow (280pt)") {
    VStack(spacing: POSMetrics.regular.spacing.small) {
        POSNoticeView<EmptyView>(
            title: "This cart was already resumed or deleted elsewhere.",
            icon: Image(systemName: "exclamationmark.triangle"),
            style: .alertLowest,
            onDismiss: {}
        )
        POSNoticeView<EmptyView>(
            title: "This cart may still show in Saved carts.",
            icon: Image(systemName: "exclamationmark.triangle"),
            style: .alertLowest,
            onDismiss: {}
        )
    }
    // swiftlint:disable:next pos_hardcoded_frame_size
    .frame(width: 280)
    .posPadding(\.medium)
}

#Preview("Banner that fits to width") {
    POSNoticeView<AnyView>(
        title: "Example Notice",
        icon: Image(systemName: "info.circle")
    )
    .fixedSize(horizontal: true, vertical: true)
    .posPadding(\.medium)
}
