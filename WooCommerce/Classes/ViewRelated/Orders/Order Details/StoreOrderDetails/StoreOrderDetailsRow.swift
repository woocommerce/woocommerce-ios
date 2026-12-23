import Foundation
import Yosemite

/// View-agnostic content of one Order Details row for the Store Design System screen.
enum StoreOrderDetailsRowContent {
    case summary(SummaryTableViewCellViewModel)
    case product(ProductDetailsCellViewModel, addOns: [OrderItemProductAddOn])
    case customAmount(OrderDetailsCustomAmountCellViewModel)
    case ledger([OrderPaymentDetailsViewModel.LedgerLine])
    case paymentLine(OrderDetailsDataSource.PaymentLine)
    case refund(OrderDetailsDataSource.PaymentLine)
    case receiptLink(OrderDetailsDataSource.PaymentLine)
    case editableText(EditableText)
    case button(ActionButton)
    case navigation(Navigation)
    case titleValue(TitleValue)
    case subscription(OrderSubscriptionTableViewCellViewModel)
    case shippingLine(ShippingLineRowViewModel)
    case shipment(OrderDetailsShipmentContent)
    case iconText(IconText)
    case footnoteLink(title: String, accessibilityHint: String)
    case tracking(provider: String?, number: String, shipmentDate: String)
    case add(OrderDetailsDataSource.AddRow)
    case noteHeader(String)
    case note(OrderNoteHeading, contents: String?)
    case trash

    struct ActionButton {
        enum Style {
            case primary
            case secondary
        }

        let title: String
        let style: Style
        var accessibilityIdentifier: String?
        let action: OrderDetailsDataSource.CellActionType
    }

    /// Text with an edit button, or an add button while there is nothing to edit.
    struct EditableText {
        var title: String?
        var lines: [String] = []
        let isEditable: Bool
        let editAccessibilityLabel: String
        let addTitle: String
        let action: OrderDetailsDataSource.CellActionType
    }

    /// A row that opens another screen when selected.
    struct Navigation {
        let title: String
        let showsDisclosureIndicator: Bool
        let accessibilityLabel: String
        let accessibilityHint: String
        var showsSeparator = true
    }

    struct TitleValue {
        let title: String
        let value: String
        var isValueStrong = false
    }

    /// A shipping label row: a shipment icon, a title and text under it.
    struct IconText {
        let title: String
        let text: String
        var menu: OrderDetailsDataSource.Menu?
    }
}

struct StoreOrderDetailsRow: Identifiable {
    /// The data source position, which the shared routing still keys on.
    let indexPath: IndexPath
    let content: StoreOrderDetailsRowContent
    /// The legacy table offers copying these rows through a swipe action.
    var canCopy = false

    var id: IndexPath { indexPath }
}

struct StoreOrderDetailsSection: Identifiable {
    enum Header: Equatable {
        /// Uppercase caption on the screen background.
        case caption(String)
        /// Title on the section surface.
        case title(String)
        /// Title on the section surface with a menu.
        case titleWithMenu(String, OrderDetailsDataSource.Menu)
    }

    /// The data source section index.
    let id: Int
    let header: Header?
    let rows: [StoreOrderDetailsRow]
}

extension OrderDetailsDataSource {
    /// Maps the table sections to content for the Store Design System screen.
    /// Rows whose content is missing are left out, and the rest keep their table index paths.
    func storeSections() -> [StoreOrderDetailsSection] {
        sections.enumerated().map { sectionIndex, section in
            let rows: [StoreOrderDetailsRow] = section.rows.enumerated().compactMap { rowIndex, row in
                let indexPath = IndexPath(row: rowIndex, section: sectionIndex)
                guard let content = storeRowContent(for: row, at: indexPath) else {
                    return nil
                }
                return StoreOrderDetailsRow(indexPath: indexPath, content: content, canCopy: checkIfCopyingIsAllowed(for: indexPath))
            }
            return StoreOrderDetailsSection(id: sectionIndex,
                                            header: storeHeader(for: section, at: sectionIndex),
                                            rows: rows)
        }
    }
}

private extension OrderDetailsDataSource {
    func storeHeader(for section: Section, at index: Int) -> StoreOrderDetailsSection.Header? {
        // The legacy table removes the first header.
        guard index > 0, let title = section.title, title.isNotEmpty else {
            return nil
        }
        switch section.headerStyle {
        case .twoColumn:
            return .caption(title)
        case .primary:
            return .title(title)
        case .actionablePrimary:
            if section.category == .products {
                return .titleWithMenu(title, .products)
            }
            return shippingLabel(at: IndexPath(row: 0, section: index)).map { .titleWithMenu(title, .shippingLabel($0)) } ?? .title(title)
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
        case .payment:
            return .ledger(OrderPaymentDetailsViewModel(order: order).ledgerLines.filter { !$0.isHidden })
        case .customerPaid, .netAmount:
            return paymentLine(for: row, at: indexPath).map { .paymentLine($0) }
        case .refund:
            return paymentLine(for: row, at: indexPath).map { .refund($0) }
        case .seeReceipt:
            return paymentLine(for: row, at: indexPath).map { .receiptLink($0) }
        case .collectCardPaymentButton:
            return .button(.init(title: Titles.collectPayment,
                                 style: .primary,
                                 accessibilityIdentifier: "order-details-collect-payment-button",
                                 action: .collectPayment))
        case .issueRefundButton:
            return .button(.init(title: IssueRefundTableViewCell.Localization.buttonTitle,
                                 style: .secondary,
                                 accessibilityIdentifier: "order-details-issue-refund-button",
                                 action: .issueRefund))
        case .customerNote:
            return .editableText(.init(title: quotedCustomerNote == nil ? nil : Title.customerNote,
                                       lines: [quotedCustomerNote].compactMap { $0 },
                                       isEditable: quotedCustomerNote != nil,
                                       editAccessibilityLabel: Accessibility.updateCustomerNote,
                                       addTitle: Titles.addCustomerNote,
                                       action: .editCustomerNote))
        case .shippingAddress:
            let content = shippingAddressContent
            return .editableText(.init(title: content.title,
                                       lines: [content.name, content.address].compactMap { $0 }.filter(\.isNotEmpty),
                                       isEditable: content.hasAddress,
                                       editAccessibilityLabel: Accessibility.updateShippingAddress,
                                       addTitle: Titles.addShippingAddress,
                                       action: .editShippingAddress))
        case .billingDetail:
            return .navigation(.init(title: Footer.showBilling,
                                     showsDisclosureIndicator: true,
                                     accessibilityLabel: Accessibility.billingLabel,
                                     accessibilityHint: Accessibility.billingHint))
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
        case .shipmentDetails:
            return shipmentContent(at: indexPath).map { .shipment($0) }
        case .shippingLabelProducts:
            return shippingLabelItemsText(at: indexPath).map {
                .navigation(.init(title: $0,
                                  showsDisclosureIndicator: true,
                                  accessibilityLabel: Accessibility.shippingLabelProductsLabel,
                                  accessibilityHint: Accessibility.shippingLabelProductsHint,
                                  showsSeparator: false))
            }
        case .shippingLabelReprintButton:
            return shippingLabel(at: indexPath).map {
                .button(.init(title: Titles.reprintShippingLabel, style: .secondary, action: .reprintShippingLabel(shippingLabel: $0)))
            }
        case .shippingLabelPrintingInfo:
            return .footnoteLink(title: Title.shippingLabelPrintingInfoAction, accessibilityHint: Accessibility.shippingLabelPrintingInfoHint)
        case .shippingLabelTrackingNumber:
            return shippingLabel(at: indexPath).map {
                .iconText(.init(title: Title.shippingLabelTrackingNumberTitle, text: $0.trackingNumber, menu: .shippingLabelTracking($0)))
            }
        case .shippingLabelRefunded:
            return shippingLabelRefundContent(at: indexPath).map { .iconText(.init(title: $0.title, text: $0.text)) }
        case .shippingLabelDetail:
            let content = shippingLabelDetailContent
            return .navigation(.init(title: content.title,
                                     showsDisclosureIndicator: true,
                                     accessibilityLabel: content.accessibilityLabel,
                                     accessibilityHint: content.accessibilityHint ?? ""))
        case .tracking:
            return trackingContent(at: indexPath).map { .tracking(provider: $0.provider, number: $0.number, shipmentDate: $0.shipmentDate) }
        case .trackingAdd, .addOrderNote:
            return addRow(for: row).map { .add($0) }
        case .orderNoteHeader:
            return noteHeaderText(at: indexPath).map { .noteHeader($0) }
        case .orderNote:
            return orderNoteContent(at: indexPath).map {
                .note(OrderNoteHeading(isCustomerNote: $0.note.isCustomerNote,
                                       isSystemAuthor: $0.note.isSystemAuthor,
                                       author: $0.note.author,
                                       dateCreated: $0.time),
                      contents: $0.contents)
            }
        case .trashOrder:
            return .trash
        case .attributionOrigin, .attributionSourceType, .attributionCampaign, .attributionSource, .attributionMedium,
                .attributionDeviceType, .attributionSessionPageViews:
            return attributionTitleAndValue(for: row).map { .titleValue(.init(title: $0.title, value: $0.value)) }
        }
    }
}
