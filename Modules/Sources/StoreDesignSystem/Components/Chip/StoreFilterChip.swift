import SwiftUI

/// A compact control that represents a filter or selection in context: a label between optional leading
/// and trailing icons, outlined while resting and tonal while selected.
///
/// - Note: The design defines a single outlined style and no sizes, so none are modelled. The visible
///   chip keeps its compact design height while the tap target extends to the HIG minimum, as
///   ``StoreSegmentedControl`` does. The chip owns no state: the caller passes `isSelected` and decides
///   what a tap means in `action`. `isSelected` means "a filter is applied" and drives both the tonal
///   style and the VoiceOver `.isSelected` trait, whether the tap toggles the filter or opens further
///   options — so a chip that only opens a sheet passes `true` only while its filter is in effect.
public struct StoreFilterChip: View {
    private let title: String
    private let icon: StoreIconImage?
    private let isSelected: Bool
    private let trailingIcon: StoreIconImage?
    private let action: () -> Void

    /// - Parameters:
    ///   - title: The chip's label.
    ///   - icon: An optional leading icon, e.g. a filter glyph or a sort direction arrow.
    ///   - isSelected: Whether the filter is applied. The caller owns the state and updates it from `action`.
    ///   - trailingIcon: An optional trailing icon, e.g. `StoreIcon.AngleDown.regular` when the chip opens further options.
    ///   - action: Called on tap.
    public init(_ title: String,
                icon: StoreIconImage? = nil,
                isSelected: Bool,
                trailingIcon: StoreIconImage? = nil,
                action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.isSelected = isSelected
        self.trailingIcon = trailingIcon
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            StoreFilterChipLabel(title, icon: icon, isSelected: isSelected, trailingIcon: trailingIcon)
        }
        .buttonStyle(StorePressFeedbackButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// ``StoreFilterChip`` that opens a menu of options; the caller updates `title` from the picked option.
public struct StoreFilterChipMenu<Content: View>: View {
    private let title: String
    private let icon: StoreIconImage?
    private let isSelected: Bool
    private let trailingIcon: StoreIconImage?
    private let isIconOnly: Bool
    private let content: Content

    /// - Parameter isIconOnly: Shows only `icon`; `title` stays as the VoiceOver label.
    public init(_ title: String,
                icon: StoreIconImage? = nil,
                isSelected: Bool,
                trailingIcon: StoreIconImage? = StoreIcon.AngleDown.regular,
                isIconOnly: Bool = false,
                @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.isSelected = isSelected
        self.trailingIcon = trailingIcon
        self.isIconOnly = isIconOnly
        self.content = content()
    }

    public var body: some View {
        Menu {
            content
        } label: {
            StoreFilterChipLabel(title, icon: icon, isSelected: isSelected, trailingIcon: trailingIcon, isIconOnly: isIconOnly)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The visible chip shared by ``StoreFilterChip`` and ``StoreFilterChipMenu``.
/// Icons are decorative: the title alone is the VoiceOver label.
struct StoreFilterChipLabel: View {
    @Environment(\.isEnabled) private var isEnabled

    private let title: String
    private let icon: StoreIconImage?
    private let isSelected: Bool
    private let trailingIcon: StoreIconImage?
    private let isIconOnly: Bool

    init(_ title: String,
         icon: StoreIconImage? = nil,
         isSelected: Bool,
         trailingIcon: StoreIconImage? = nil,
         isIconOnly: Bool = false) {
        self.title = title
        self.icon = icon
        self.isSelected = isSelected
        self.trailingIcon = trailingIcon
        self.isIconOnly = isIconOnly
    }

    var body: some View {
        HStack(spacing: StoreSpacing.s3) {
            if isIconOnly {
                icon?.image(size: Constants.iconSize)
                    .accessibilityLabel(title)
            } else {
                icon?.image(size: Constants.iconSize)
                    .accessibilityHidden(true)
                Text(title)
                    .storeTextStyle(Constants.textStyle)
                    .lineLimit(1)
                trailingIcon?.image(size: Constants.iconSize)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(appearance.foreground)
        .padding(.horizontal, isIconOnly ? StorePadding.p3 : StorePadding.p4)
        .frame(minWidth: StoreSize.filterChipHeight, minHeight: StoreSize.filterChipHeight)
        .background(appearance.background)
        .clipShape(RoundedRectangle(cornerRadius: StoreRadius.large))
        .overlay {
            if let border = appearance.border {
                RoundedRectangle(cornerRadius: StoreRadius.large)
                    .strokeBorder(border, lineWidth: StoreStrokeWidth.regular)
            }
        }
        .frame(minWidth: StoreSize.minimumTapTarget, minHeight: StoreSize.minimumTapTarget)
        .contentShape(Rectangle())
    }

    private var appearance: StoreFilterChipAppearance {
        StoreFilterChipAppearance(isSelected: isSelected, isEnabled: isEnabled)
    }
}

private extension StoreFilterChipLabel {
    enum Constants {
        static let textStyle: StoreTextStyle = .bodyMedium.emphasized
        static let iconSize: StoreIconSize = .extraSmall
    }
}

#Preview("Light") {
    FilterChipPreview()
}

#Preview("Dark") {
    FilterChipPreview()
        .preferredColorScheme(.dark)
}

private struct FilterChipPreview: View {
    @State private var isSelected = false
    @State private var menuOption = "All"

    var body: some View {
        VStack(alignment: .leading, spacing: StoreSpacing.s3) {
            HStack(spacing: StoreSpacing.s3) {
                StoreFilterChip("Label", isSelected: false) {}
                StoreFilterChip("Label", isSelected: false, trailingIcon: StoreIcon.AngleDown.regular) {}
                StoreFilterChip("Label", icon: StoreIcon.BarsFilter.regular, isSelected: false) {}
                StoreFilterChip("Label", icon: StoreIcon.BarsFilter.regular, isSelected: false, trailingIcon: StoreIcon.AngleDown.regular) {}
            }
            HStack(spacing: StoreSpacing.s3) {
                StoreFilterChip("Label", isSelected: true) {}
                StoreFilterChip("Label", isSelected: true, trailingIcon: StoreIcon.AngleDown.regular) {}
                StoreFilterChip("Label", icon: StoreIcon.BarsFilter.regular, isSelected: true) {}
                StoreFilterChip("Label", icon: StoreIcon.BarsFilter.regular, isSelected: true, trailingIcon: StoreIcon.AngleDown.regular) {}
            }
            HStack(spacing: StoreSpacing.s3) {
                StoreFilterChip("Disabled", isSelected: false) {}
                StoreFilterChip("Disabled", isSelected: true) {}
            }
            .disabled(true)
            StoreFilterChip("Toggle me", icon: StoreIcon.BarsFilter.regular, isSelected: isSelected) {
                isSelected.toggle()
            }
            StoreFilterChipMenu(menuOption, icon: StoreIcon.BarsFilter.regular, isSelected: false) {
                ForEach(["All", "Processing", "Completed"], id: \.self) { option in
                    Button(option) { menuOption = option }
                }
            }
            StoreFilterChipMenu("Settings", icon: StoreIcon.Gear.regular, isSelected: false, isIconOnly: true) {
                Button("Option") {}
            }
        }
        .padding(StorePadding.p5)
        .background(Color.storeSurface)
    }
}
