import StoreDesignSystem
import SwiftUI
import enum Yosemite.AnalyticsImportUpdateMode
import enum Yosemite.AnalyticsOrderDateType

/// Settings chip for the redesigned dashboard cards; reports picks and leaves saving to the caller.
struct StoreAnalyticsSettingsMenu: View {
    let showsOrderDateType: Bool
    let updateMode: AnalyticsImportUpdateMode?
    let orderDateType: AnalyticsOrderDateType?
    let isSaving: Bool
    let onSelectUpdateMode: (AnalyticsImportUpdateMode) -> Void
    let onSelectOrderDateType: (AnalyticsOrderDateType) -> Void
    let accessibilityPrefix: String

    var body: some View {
        // Like the legacy cards, Updates is hidden while its value is unknown.
        if updateMode != nil || showsOrderDateType {
            StoreFilterChipMenu(Localization.settings, icon: StoreIcon.Gear.regular, isSelected: false) {
                if updateMode != nil {
                    Menu {
                        ForEach(AnalyticsImportUpdateMode.allCases, id: \.self) { mode in
                            option(mode.localizedTitle, Self.subtitle(for: mode), isOn: mode == updateMode) {
                                onSelectUpdateMode(mode)
                            }
                            .accessibilityIdentifier("settings-update-mode-\(mode)")
                        }
                    } label: {
                        Text(Localization.updatesTitle)
                        Text(Localization.updatesSubtitle)
                    }
                    .accessibilityIdentifier("\(accessibilityPrefix)-settings-updates")
                }

                if showsOrderDateType {
                    Menu {
                        ForEach(AnalyticsOrderDateType.allCases, id: \.self) { type in
                            option(type.localizedTitle, Self.subtitle(for: type), isOn: type == orderDateType) {
                                onSelectOrderDateType(type)
                            }
                            .accessibilityIdentifier("settings-order-date-type-\(type)")
                        }
                    } label: {
                        Text(PerformanceCardOrderTypeBottomSheet.Localization.title)
                        Text(Localization.orderDateTypeSubtitle)
                    }
                    .accessibilityIdentifier("\(accessibilityPrefix)-settings-order-date-type")
                }
            }
            .disabled(isSaving)
            .accessibilityIdentifier("\(accessibilityPrefix)-settings-menu")
        }
    }

    // A Toggle keeps the option subtitle and gets the menu tick; a Picker drops the subtitle.
    private func option(_ title: String, _ subtitle: String, isOn: Bool, select: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { if $0 { select() } })) {
            Text(title)
            Text(subtitle)
        }
    }

    private static func subtitle(for mode: AnalyticsImportUpdateMode) -> String {
        switch mode {
        case .scheduled:
            return Localization.scheduledSubtitle
        case .immediate:
            return Localization.immediateSubtitle
        }
    }

    private static func subtitle(for type: AnalyticsOrderDateType) -> String {
        switch type {
        case .paid:
            return Localization.paidSubtitle
        case .allOrders:
            return Localization.placedSubtitle
        case .completed:
            return Localization.completedSubtitle
        }
    }
}

private extension StoreAnalyticsSettingsMenu {
    enum Localization {
        static let settings = NSLocalizedString(
            "storeAnalyticsSettingsMenu.settings",
            value: "Settings",
            comment: "Title of the chip that opens the analytics settings menu on a My store dashboard card."
        )
        static let updatesTitle = NSLocalizedString(
            "storeAnalyticsSettingsMenu.updatesTitle",
            value: "Updates",
            comment: "Title of the analytics settings menu row that chooses how often analytics data updates."
        )
        static let updatesSubtitle = NSLocalizedString(
            "storeAnalyticsSettingsMenu.updatesSubtitle",
            value: "How often data updates",
            comment: "Subtitle of the Updates row in the analytics settings menu on a My store dashboard card."
        )
        static let orderDateTypeSubtitle = NSLocalizedString(
            "storeAnalyticsSettingsMenu.orderDateTypeSubtitle",
            value: "What counts as order date",
            comment: "Subtitle of the Order date type row in the analytics settings menu on the Performance card."
        )
        static let scheduledSubtitle = NSLocalizedString(
            "storeAnalyticsSettingsMenu.scheduledSubtitle",
            value: "Every 12 hours",
            comment: "Subtitle of the Scheduled option in the analytics settings menu: analytics data updates every 12 hours."
        )
        static let immediateSubtitle = NSLocalizedString(
            "storeAnalyticsSettingsMenu.immediateSubtitle",
            value: "As soon as data arrives",
            comment: "Subtitle of the Immediately option in the analytics settings menu: analytics data updates right away."
        )
        static let paidSubtitle = NSLocalizedString(
            "storeAnalyticsSettingsMenu.paidSubtitle",
            value: "When paid",
            comment: "Subtitle of the Paid orders option in the analytics settings menu: orders count from their payment date."
        )
        static let placedSubtitle = NSLocalizedString(
            "storeAnalyticsSettingsMenu.placedSubtitle",
            value: "When placed",
            comment: "Subtitle of the Placed orders option in the analytics settings menu: orders count from their creation date."
        )
        static let completedSubtitle = NSLocalizedString(
            "storeAnalyticsSettingsMenu.completedSubtitle",
            value: "When marked as completed",
            comment: "Subtitle of the Completed orders option in the analytics settings menu: orders count from their completion date."
        )
    }
}

#Preview("Performance") {
    StoreAnalyticsSettingsMenu(showsOrderDateType: true,
                               updateMode: .scheduled,
                               orderDateType: .paid,
                               isSaving: false,
                               onSelectUpdateMode: { _ in },
                               onSelectOrderDateType: { _ in },
                               accessibilityPrefix: "preview")
    .padding(StorePadding.p7)
    .background(Color.storeSurface)
}

#Preview("Top Performers") {
    StoreAnalyticsSettingsMenu(showsOrderDateType: false,
                               updateMode: .immediate,
                               orderDateType: nil,
                               isSaving: false,
                               onSelectUpdateMode: { _ in },
                               onSelectOrderDateType: { _ in },
                               accessibilityPrefix: "preview")
    .padding(StorePadding.p7)
    .background(Color.storeSurface)
}
