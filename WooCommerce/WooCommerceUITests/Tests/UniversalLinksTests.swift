import UITestsFoundation
import XCTest

@MainActor
final class UniversalLinksTests: XCTestCase {

    private static let launchArguments = ["disable-animations", "mocked-wpcom-api", "-ui_testing"]

    override func setUp() {
        continueAfterFailure = false

        // XCTest runs synchronous setup on the main thread, where XCUI automation must stay.
        MainActor.assumeIsolated {

            let app = XCUIApplication()
            app.launchArguments = ["logout-at-launch"] + Self.launchArguments
            app.launch()
        }
    }

    func test_load_payments_universal_link() throws {
        try LoginFlow.login()

        try ExternalAppScreen().openUniversalLink(linkedScreen: "payments", launchArguments: Self.launchArguments)
        try PaymentsScreen().verifyPaymentsScreenLoaded()
    }

    func test_load_orders_universal_link() throws {
        // run test only on iPhone, on iPad there's an issue where the incorrect order is opened
        if UIDevice.current.userInterfaceIdiom == .phone {
            try LoginFlow.login()
            let order = try GetMocks.readSingleOrderData()

            try ExternalAppScreen().openUniversalLink(linkedScreen: "orders", launchArguments: Self.launchArguments)
            try SingleOrderScreen().verifySingleOrder(order: order)
        }
    }
}
