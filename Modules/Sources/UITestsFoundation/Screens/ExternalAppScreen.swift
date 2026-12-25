import XCTest

@MainActor
public final class ExternalAppScreen {

    public init() {}

    private let universalLinks: [String: UniversalLink] = [
        "payments": UniversalLink(
            url: "https://woocommerce.com/mobile/payments",
            destinationElement: { $0.buttons["card-reader-manuals"] }
        ),
        "orders": UniversalLink(
            url: "https://www.woocommerce.com/mobile/orders/details?blog_id=161477129&order_id=3337",
            destinationElement: { $0.tables["order-details-table-view"] }
        )
    ]

    public func openUniversalLink(linkedScreen: String, launchArguments: [String]) throws {
        guard let universalLink = universalLinks[linkedScreen] else {
            throw NSError(domain: "UI Test", code: 0, userInfo: [NSLocalizedDescriptionKey: "Universal link not found for key: \(linkedScreen)"])
        }
        guard let url = URL(string: universalLink.url) else {
            throw NSError(domain: "UI Test", code: 0, userInfo: [NSLocalizedDescriptionKey: "Invalid universal link: \(universalLink.url)"])
        }

        let app = XCUIApplication()
        app.launchArguments = launchArguments
        app.open(url)

        guard universalLink.destinationElement(app).waitForExistence(timeout: Constants.destinationWaitTimeout) else {
            throw NSError(
                domain: "UI Test",
                code: 0,
                userInfo: [NSLocalizedDescriptionKey: "Universal link did not open \(linkedScreen)"]
            )
        }
    }

    private struct UniversalLink {
        let url: String
        let destinationElement: (XCUIApplication) -> XCUIElement
    }

    private enum Constants {
        static let destinationWaitTimeout: TimeInterval = 30
    }
}
