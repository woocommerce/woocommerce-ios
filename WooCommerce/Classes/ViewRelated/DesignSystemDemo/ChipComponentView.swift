#if DEBUG || ALPHA
import SwiftUI
import StoreDesignSystem

struct ChipComponentView: View {
    private static let filters = ["All", "Processing", "On hold", "Completed", "Refunded"]

    @State private var showsLeadingIcon = true
    @State private var showsTrailingIcon = false
    @State private var isEnabled = true
    @State private var selectedFilters: Set<String> = ["Processing"]
    @State private var menuFilter = "All"

    var body: some View {
        ComponentDemoScaffold(title: "Chip") {
            Toggle("Leading icon", isOn: $showsLeadingIcon)
            Toggle("Trailing icon", isOn: $showsTrailingIcon)
            Toggle("Enabled", isOn: $isEnabled)
        } preview: {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: StoreSpacing.s3) {
                    ForEach(Self.filters, id: \.self) { filter in
                        StoreFilterChip(filter,
                                        icon: showsLeadingIcon ? StoreIcon.BarsFilter.regular : nil,
                                        isSelected: selectedFilters.contains(filter),
                                        trailingIcon: showsTrailingIcon ? StoreIcon.AngleDown.regular : nil) {
                            toggle(filter)
                        }
                    }
                    menuChip
                }
                .padding(.horizontal)
            }
            .disabled(!isEnabled)
        }
    }

    /// `StoreFilterChipLabel` as the label of a native menu, as the dashboard date range picker uses it.
    private var menuChip: some View {
        Menu {
            ForEach(Self.filters, id: \.self) { filter in
                Button(filter) { menuFilter = filter }
            }
        } label: {
            StoreFilterChipLabel(menuFilter,
                                 icon: showsLeadingIcon ? StoreIcon.BarsFilter.regular : nil,
                                 isSelected: false,
                                 trailingIcon: StoreIcon.AngleDown.regular)
        }
    }

    private func toggle(_ filter: String) {
        if selectedFilters.contains(filter) {
            selectedFilters.remove(filter)
        } else {
            selectedFilters.insert(filter)
        }
    }
}

#Preview {
    NavigationStack {
        ChipComponentView()
    }
}

#Preview("Dark") {
    NavigationStack {
        ChipComponentView()
    }
    .preferredColorScheme(.dark)
}
#endif
