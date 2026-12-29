import SwiftUI

struct POSSettingsCard: View {
    @Environment(\.posMetrics) private var metrics
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let title: String
    let subtitle: String
    let isSelected: Bool
    let action: () -> Void

    init(title: String, subtitle: String, isSelected: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.isSelected = isSelected
        self.action = action
    }

    /// On phone the selected detail replaces the list, so retaining a selection border on the
    /// off-screen row adds no information and makes the stroke visible during an interactive pop.
    private var showsSelectionBorder: Bool {
        isSelected && horizontalSizeClass == .regular
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: metrics.padding.xSmall) {
                Text(title)
                    .font(.posBodyLargeBold)
                    .foregroundStyle(Color.posOnSurface)
                Text(subtitle)
                    .font(.posBodyMediumRegular())
                    .foregroundStyle(.secondary)
            }
            .posPadding(\.medium)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.posSurfaceContainerLowest)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .posItemCardBorderStyles()
            .overlay {
                if showsSelectionBorder {
                    RoundedRectangle(cornerRadius: POSCornerRadiusStyle.medium.value)
                        .stroke(Color.posOnSurface, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.posPlain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(title), \(subtitle)")
    }
}

#if DEBUG
#Preview {
    VStack(spacing: POSMetrics.regular.spacing.small) {
        POSSettingsCard(
            title: "Documentation",
            subtitle: "Learn more about accepting mobile payments",
            isSelected: true,
            action: { }
        )
        POSSettingsCard(
            title: "Documentation",
            subtitle: "Learn more about accepting mobile payments",
            isSelected: false,
            action: { }
        )
    }
}
#endif
