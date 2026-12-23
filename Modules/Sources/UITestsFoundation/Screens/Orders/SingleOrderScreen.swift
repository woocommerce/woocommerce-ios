import ScreenObject
import XCTest

@MainActor
public final class SingleOrderScreen: ScreenObject {

    private let editOrderButtonGetter: (XCUIApplication) -> XCUIElement = {
        $0.buttons["order-details-edit-button"]
    }

    // The legacy table and the Store Design System screen use the same identifiers on different element types.
    private let summaryCellTitleGetter: (XCUIApplication) -> XCUIElement = {
        $0.descendants(matching: .any).matching(identifier: "summary-table-view-cell-title-label").firstMatch
    }

    private let summaryCellPaymentStatusGetter: (XCUIApplication) -> XCUIElement = {
        $0.descendants(matching: .any).matching(identifier: "summary-table-view-cell-payment-status-label").firstMatch
    }

    private let collectPaymentButtonGetter: (XCUIApplication) -> XCUIElement = {
        $0.descendants(matching: .any).matching(identifier: "order-details-collect-payment-button").firstMatch
    }

    private var editOrderButton: XCUIElement { editOrderButtonGetter(app) }

    private var collectPaymentButton: XCUIElement { collectPaymentButtonGetter(app) }

    private var orderDetailsList: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "order-details-table-view").firstMatch
    }

    public init(app: XCUIApplication = XCUIApplication()) throws {
        try super.init(
            expectedElementGetters: [ summaryCellTitleGetter, summaryCellPaymentStatusGetter ],
            app: app
        )
    }

    @discardableResult
    public func verifySingleOrderScreenLoaded() throws -> Self {
        XCTAssertTrue(isLoaded)
        return self
    }

    @discardableResult
    public func verifySingleOrder(order: OrderData) throws -> Self {
        let orderTotalPredicate = NSPredicate(format: "label CONTAINS %@", order.total)

        // Check that navigation bar contains order number
        let orderNumberPredicate = NSPredicate(format: "identifier CONTAINS %@ OR label CONTAINS %@", order.number, order.number)
        XCTAssertTrue(app.navigationBars.matching(orderNumberPredicate).firstMatch.exists, "No navigation bar found for order \(order.number)")

        // Check order status and total
        let orderDetailTableView = orderDetailsList
        XCTAssertTrue(orderDetailTableView.buttons["order-status-\(order.status)"].exists)
        XCTAssertTrue(app.otherElements.containing(orderTotalPredicate).element.exists)

        // Check name on order summary
        let customerName = "\(order.billing.first_name) \(order.billing.last_name)"
        XCTAssertEqual(summaryCellTitleGetter(app).label.lowercased(), customerName.lowercased())

        // Check product(s) on order
        for product in order.line_items {
            let productName = orderDetailTableView.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", product.name)).firstMatch
            XCTAssertTrue(productName.isFullyVisibleOnScreen(), "'\(product.name)' is missing!")
        }

        return self
    }

    public func tapCollectPaymentButton() throws -> PaymentMethodsScreen {
        let orderDetailTableView = orderDetailsList

        while !collectPaymentButton.isFullyVisibleOnScreen() {
            // Manually do a shorter swipe up here instead of using `.swipeUp` because on smaller screen,
            // the swipe passes the Collect Payment Button.
            let startCoord = orderDetailTableView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            let endCoord = orderDetailTableView.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            startCoord.press(forDuration: 0.01, thenDragTo: endCoord)
        }

        collectPaymentButton.tap()

        return try PaymentMethodsScreen()
    }

    @discardableResult
    public func goBackToOrdersScreen() throws -> OrdersScreen {
        let orderDetailTableView = orderDetailsList

        guard orderDetailTableView.horizontalSizeClass == .compact else {
            return try OrdersScreen()
        }

        // Duo puts the system back button in the vertical bar, outside the navigation bar.
        let systemBackButton = app.buttons["BackButton"]
        if systemBackButton.exists {
            systemBackButton.tap()
        } else {
            pop()
        }
        return try OrdersScreen()
    }

    public func tapEditOrderButton() throws -> UnifiedOrderScreen {
        editOrderButton.tap()
        return try UnifiedOrderScreen(flow: .editing)
    }
}
