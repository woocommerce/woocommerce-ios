import Foundation
import Testing
import struct Yosemite.POSOrder
@testable import PointOfSale

@MainActor
struct POSOrderListViewTests {
    @Test(arguments: ["Pay in Person", "Other", "Scan to Pay", "Credit card (WooPayments)"])
    func test_displayedPaymentMethod_when_order_has_title_then_returns_it(title: String) {
        #expect(makeOrder(paymentMethodTitle: title).displayedPaymentMethod == title)
    }

    @Test(arguments: ["", "  \n"])
    func test_displayedPaymentMethod_when_title_is_blank_then_returns_nil(title: String) {
        #expect(makeOrder(paymentMethodTitle: title).displayedPaymentMethod == nil)
    }

    @Test
    func test_orderRowAccessibilityLabel_when_order_has_payment_method_then_includes_it() {
        #expect(makeAccessibilityLabel(paymentMethod: "Scan to Pay")
                == "Order #12, Total $10.00, Today, Status: Completed, Payment method: Scan to Pay, Email: a@example.com")
    }

    @Test
    func test_orderRowAccessibilityLabel_when_order_has_no_payment_method_then_omits_it() {
        #expect(makeAccessibilityLabel(paymentMethod: nil) == "Order #12, Total $10.00, Today, Status: Completed, Email: a@example.com")
    }
}

private extension POSOrderListViewTests {
    func makeOrder(paymentMethodTitle: String) -> POSOrder {
        POSOrder(id: 1,
                 number: "12",
                 dateCreated: .init(),
                 status: .completed,
                 formattedTotal: "$10.00",
                 formattedSubtotal: "$10.00",
                 paymentMethodID: "",
                 paymentMethodTitle: paymentMethodTitle,
                 formattedDiscountTotal: nil,
                 formattedTotalTax: "$0.00",
                 formattedPaymentTotal: "$10.00")
    }

    func makeAccessibilityLabel(paymentMethod: String?) -> String {
        POSOrderListView.Localization.orderRowAccessibilityLabel(orderNumber: "12",
                                                                 total: "$10.00",
                                                                 date: "Today",
                                                                 email: "a@example.com",
                                                                 status: "Completed",
                                                                 paymentMethod: paymentMethod)
    }
}
