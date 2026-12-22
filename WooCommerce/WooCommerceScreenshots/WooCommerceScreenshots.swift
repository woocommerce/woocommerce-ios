import Embassy
import ScreenObject
import UITestsFoundation
import XCTest

class WooCommerceScreenshots: XCTestCase {

    private var screenshotOrientation: UIDeviceOrientation {
        UIDevice.current.userInterfaceIdiom == .pad || XCUIScreen.screens.count > 1 ? .landscapeLeft : .portrait
    }

    override func setUpWithError() throws {
        super.setUp()
        continueAfterFailure = false

        XCUIDevice.shared.orientation = UIDeviceOrientation.portrait

        try startWebServer()
    }

    override func tearDown() {
        super.tearDown()
        stopWebServer()
    }

    @MainActor func testScreenshots() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        setupSnapshot(app)
        let shouldShowPOS = UIDevice.current.userInterfaceIdiom == .pad
        app.launchEnvironment["SCREENSHOTS_SHOW_POS"] = String(shouldShowPOS)
        app.launchArguments.append("mocked-network-layer")
        app.launchArguments.append("use-mocked-card-present-payment")
        app.launchArguments.append("-simulate-stripe-card-reader")
        app.launchArguments.append("disable-animations")
        app.launchArguments.append("-mocks-push-notification")
        // The redesign shows placeholder cards, so screenshots keep the current ones until it ships.
        app.launchArguments.append(contentsOf: ["-com.woocommerce.featureflag.override.analyticsCardsRedesign", "NO"])
        if shouldShowPOS {
            app.launchArguments.append("bypass-pos-eligibility-checks")
            app.launchArguments.append("load-mocked-pos-products")
            app.launchArguments.append("bypass-pos-order-syncing")
            // The onboarding guide covers POS when it opens.
            app.launchArguments.append(contentsOf: ["-com.woocommerce.featureflag.override.pointOfSaleOnboardingGuide", "NO"])
        }
        app.launchArguments.append("bypass-card-present-payment")
        app.launchArguments.append(contentsOf: ["-mocks-port", "\(server.listenAddress.port)"])

        app.launch()

        addUIInterruptionMonitor(withDescription: "System Dialog") { alert in
            let buttons = alert.buttons.allElementsBoundByIndex
            // Try to tap the "Allow" button, but make it work in any language.
            if buttons.count >= 2 {
                buttons[1].tap()
                return true
            }

            return false
        }

        // Triggers any pending system dialogs (like push notification permissions).
        // The interruption monitor above only activates when the app receives user interaction.
        app.tap()

        // My Store
        try TabNavComponent()
            .goToMyStoreScreen()
            .dismissTopBannerIfNeeded()
            .then { screen in
                XCTAssertEqual(screen.app.buttons["tab-bar-pos-item"].exists, shouldShowPOS,
                               "The POS tab must match the screenshot configuration.")
            }
            .thenTakeScreenshot(named: "order-dashboard", orientation: screenshotOrientation)

        // Orders
        try TabNavComponent()
        .goToOrdersScreen()
        .startOrderCreation()
        .thenTakeScreenshot(named: "order-creation", orientation: screenshotOrientation)
        .cancelOrderCreation()

        // Collect payment
        .tapOrder(atIndex: 0)
        .tapCollectPaymentButton()

        .tapCardPresentPayment()
        .thenTakeScreenshot(named: "order-payment", orientation: screenshotOrientation)

        .goBackToPaymentMethodsScreen()
        .goBackToOrderScreen()
        .goBackToOrdersScreen()

        // POS - iPad only
        if UIDevice.current.userInterfaceIdiom == .pad {
            try TabNavComponent()
                .goToPOSScreen()
                .tapAddProduct(productID: 1)
                .tapAddProduct(productID: 2)
                .thenTakeScreenshot(named: "pos-dashboard", orientation: .landscapeLeft)
                .tapConnectReader()
                .waitForReaderConnected()
                .tapCheckout()
                .waitForTotalsLoaded()
                .waitForCardPaymentReady()
                .thenTakeScreenshot(named: "pos-payment", orientation: .landscapeLeft)
                .tapCashPayment()
                .tapMarkPaymentComplete()
                .waitForPaymentSuccess()
                .thenTakeScreenshot(named: "pos-success", orientation: .landscapeLeft)
                .tapMenuButton()
                .tapExitMenuItem()
                .confirmExitPOS()
        }

        // Products
        try TabNavComponent()
        .goToProductsScreen()
        .tapAddProduct()
        .thenTakeScreenshot(named: "product-add", orientation: screenshotOrientation)

        .openNotificationCenterForScreenshot()
        .thenTakeScreenshot(named: "order-notification", orientation: screenshotOrientation)
    }

    private let loop = try! SelectorEventLoop(selector: try! KqueueSelector())

    private let queue = DispatchQueue(label: "screenshots-asset-server")

    private lazy var server = DefaultHTTPServer(eventLoop: loop, app: handleWebRequest)

    func startWebServer() throws {
        try queue.sync {
            /// Start HTTP server to listen on the port
            try self.server.start()
            debugPrint("Web Server running on port \(self.server.listenAddress.port)")
        }

        queue.async {
            /// Run event loop
            self.loop.runForever()
        }
    }

    /// This method handles web requests to the asset server running in the test process. It allows for retrieving assets by name, so
    /// passing in `/test-image` will cause the server to return the bits for the item in the `ScreenshotImages.xcassets` catalogue
    /// named `test-image`. Right now only `png` images are supported, though we could add support for additional items over time as needed.
    func handleWebRequest(env: [String: Any], startResponse: ((String, [(String, String)]) -> ()), sendBody: ((Data) -> ())) {
        /// Extract the path, so http://localhost:9285/foo-bar would be `/foo-bar` here.
        /// See https://github.com/envoy/Embassy#whats-swsgi-swift-web-server-gateway-interface for more about PATH_INFO
        guard let path = env["PATH_INFO"] as? String else {
            startResponse("404 Not Found", [])
            sendBody(Data())
            return
        }

        /// Remove the leading `/`, so we're left with `foo-bar`
        let assetName = path.replacingOccurrences(of: "^/", with: "", options: .regularExpression)

        /// Lookup the `assetName` in this bundle
        let bundle = Bundle(for: Self.self)

        guard
            let image = UIImage(named: assetName, in: bundle, compatibleWith: nil),
            let data = image.pngData()
        else {
            startResponse("404 Not Found", [])
            sendBody(Data())
            return
        }

        /// HTTP Header
        startResponse("200 OK", [
            ("Content-Type", "image/png"),
            ("Content-Length", "\(data.count)")
        ])

        /// HTTP Body Data
        sendBody(data)

        /// HTTP EOF
        sendBody(Data())
    }

    func stopWebServer() {
        self.server.stop()
        self.loop.stop()
    }
}

fileprivate var screenshotCount = 0

extension BaseScreen {

    @MainActor @discardableResult
    func thenTakeScreenshot(named title: String, orientation: UIDeviceOrientation = .portrait) -> Self {
        XCUIDevice.shared.orientation = orientation
        screenshotCount += 1

        let mode = XCUIDevice.inDarkMode ? "dark" : "light"
        let filename = "\(screenshotCount)-\(mode)-\(title)"

        snapshot(filename, timeWaitingForIdle: 0)

        return self
    }
}

extension ScreenObject {

    @MainActor @discardableResult
    func openNotificationCenterForScreenshot() -> Self {
        let appFrame = app.windows.firstMatch.frame
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        springboard.activate()
        // A window anchor preserves the active display; application coordinates use Duo's outer display.
        guard let homeWindow = springboard.windows.allElementsBoundByIndex.first(where: {
            abs($0.frame.width - appFrame.width) < 1 && abs($0.frame.height - appFrame.height) < 1 && $0.icons.firstMatch.exists
        }) else {
            XCTFail("The active display's Home window must be available before opening Notification Center.")
            return self
        }
        let top = homeWindow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
        let bottom = homeWindow.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        top.press(forDuration: 0.1, thenDragTo: bottom)

        // The fixture amount uses either decimal separator across the supported translations.
        let notification = springboard.windows["SBCoverSheetWindow"].buttons
            .matching(NSPredicate(format: "label MATCHES %@", ".*13[.,]98.*")).firstMatch
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: notification)
        if XCTWaiter.wait(for: [visible], timeout: 20) != .completed {
            XCTFail("The mocked order notification must be visible before capturing it.")
        }
        return self
    }

    @MainActor @discardableResult
    func thenTakeScreenshot(named title: String, orientation: UIDeviceOrientation = .portrait) -> Self {
        XCUIDevice.shared.orientation = orientation
        screenshotCount += 1

        let mode = XCUIDevice.inDarkMode ? "dark" : "light"
        let filename = "\(screenshotCount)-\(mode)-\(title)"

        snapshot(filename, timeWaitingForIdle: 0)

        return self
    }
}
