import Foundation
import Yosemite

/// View-agnostic content of one Order Details row for the Store Design System screen.
enum StoreOrderDetailsRowContent {
    case summary(SummaryTableViewCellViewModel)
    case product(ProductDetailsCellViewModel, addOns: [OrderItemProductAddOn])
    case customAmount(OrderDetailsCustomAmountCellViewModel)
    case button(ActionButton)
    case navigation(Navigation)
    case titleValue(TitleValue)
    case subscription(OrderSubscriptionTableViewCellViewModel)
    case shippingLine(ShippingLineRowViewModel)
    case trash

    struct ActionButton {
        enum Style {
            case primary
            case secondary
        }

        let title: String
        let style: Style
        let action: OrderDetailsDataSource.CellActionType
    }

    /// A row that opens another screen when selected.
    struct Navigation {
        let title: String
        let showsDisclosureIndicator: Bool
        let accessibilityLabel: String
        let accessibilityHint: String
    }

    struct TitleValue {
        let title: String
        let value: String
        var isValueStrong = false
    }
}

struct StoreOrderDetailsRow: Identifiable {
    /// The data source position, which the shared routing still keys on.
    let indexPath: IndexPath
    let content: StoreOrderDetailsRowContent

    var id: IndexPath { indexPath }
}

struct StoreOrderDetailsSection: Identifiable {
    enum Header: Equatable {
        /// Uppercase caption on the screen background.
        case caption(String)
        /// Title on the section surface.
        case title(String)
        /// Title on the section surface with a menu that offers creating a shipping label.
        case titleWithCreateShippingLabelMenu(String)
    }

    /// The data source section index.
    let id: Int
    let header: Header?
    let rows: [StoreOrderDetailsRow]
}

extension OrderDetailsDataSource {
    /// Maps the table sections to content for the Store Design System screen.
    /// Rows that the screen does not render yet are left out, and the rest keep their table index paths.
    func storeSections() -> [StoreOrderDetailsSection] {
        sections.enumerated().map { sectionIndex, section in
            let rows: [StoreOrderDetailsRow] = section.rows.enumerated().compactMap { rowIndex, row in
                let indexPath = IndexPath(row: rowIndex, section: sectionIndex)
                guard let content = storeRowContent(for: row, at: indexPath) else {
                    return nil
                }
                return StoreOrderDetailsRow(indexPath: indexPath, content: content)
            }
            return StoreOrderDetailsSection(id: sectionIndex,
                                            header: storeHeader(for: section, isFirst: sectionIndex == 0),
                                            rows: rows)
        }
    }
}

private extension OrderDetailsDataSource {
    func storeHeader(for section: Section, isFirst: Bool) -> StoreOrderDetailsSection.Header? {
        // The legacy table removes the first header.
        guard !isFirst, let title = section.title, title.isNotEmpty else {
            return nil
        }
        switch section.headerStyle {
        case .twoColumn:
            return .caption(title)
        case .primary:
            return .title(title)
        case .actionablePrimary:
            return section.category == .products ? .titleWithCreateShippingLabelMenu(title) : .title(title)
        }
    }

    func storeRowContent(for row: Row, at indexPath: IndexPath) -> StoreOrderDetailsRowContent? {
        switch row {
        case .summary:
            return .summary(SummaryTableViewCellViewModel(order: order,
                                                          status: lookUpOrderStatus(for: order),
                                                          isEditButtonVisible: true))
        case .aggregateOrderItem:
            return aggregateOrderItemContent(at: indexPath.row).map { .product($0.viewModel, addOns: $0.addOns) }
        case .customAmount:
            return customAmounts[safe: indexPath.row].map {
                .customAmount(.init(customAmount: $0, currency: order.currency, currencyFormatter: currencyFormatter))
            }
        case .markCompleteButton(let style, _):
            return .button(.init(title: Titles.markComplete, style: style == .primary ? .primary : .secondary, action: .markComplete))
        case .customFields:
            return .navigation(.init(title: Title.customFields,
                                     showsDisclosureIndicator: false,
                                     accessibilityLabel: Accessibility.customFieldsLabel,
                                     accessibilityHint: Accessibility.customFieldsHint))
        case .refundedProducts:
            return .navigation(.init(title: refundedProductsText,
                                     showsDisclosureIndicator: true,
                                     accessibilityLabel: Accessibility.refundedProductsLabel,
                                     accessibilityHint: Accessibility.refundedProductsHint))
        case .additionalCheckoutField:
            return additionalCheckoutField(at: indexPath).map { .titleValue(.init(title: $0.label, value: $0.value)) }
        case .subscriptions:
            return orderSubscriptions(at: indexPath).map { .subscription(OrderSubscriptionTableViewCellViewModel(subscription: $0)) }
        case .giftCards:
            return giftCard(at: indexPath).map {
                .titleValue(.init(title: $0.code, value: giftCardAmountText(for: $0) ?? "", isValueStrong: true))
            }
        case .shippingLine:
            return shippingLines[safe: indexPath.row].map {
                .shippingLine(ShippingLineRowViewModel(shippingLine: $0, currency: order.currency, shippingMethods: siteShippingMethods, editable: false))
            }
        case .trashOrder:
            return .trash
        default:
            return attributionContent(for: row).map { .titleValue($0) }
        }
    }

    func attributionContent(for row: Row) -> StoreOrderDetailsRowContent.TitleValue? {
        let attribution = order.attributionInfo
        typealias Strings = Localization.AttributionInfo
        switch row {
        case .attributionOrigin:
            return .init(title: Strings.origin, value: attribution?.origin ?? Strings.unknown)
        case .attributionSourceType:
            return .init(title: Strings.sourceType, value: attribution?.sourceType ?? "")
        case .attributionCampaign:
            return .init(title: Strings.campaign, value: attribution?.campaign ?? "")
        case .attributionSource:
            return .init(title: Strings.source, value: attribution?.source ?? "")
        case .attributionMedium:
            return .init(title: Strings.medium, value: attribution?.medium ?? "")
        case .attributionDeviceType:
            return .init(title: Strings.deviceType, value: attribution?.deviceType ?? "")
        case .attributionSessionPageViews:
            return .init(title: Strings.sessionPageViews, value: attribution?.sessionPageViews ?? "")
        default:
            return nil
        }
    }
}
