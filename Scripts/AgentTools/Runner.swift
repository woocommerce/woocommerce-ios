import Testing
import UIKit
import XCTest
#if APP_TESTS
import WordPressAuthenticator
@testable import WooCommerce
@testable import WooCommerceTests
#endif

@main @MainActor
struct Runner {
    static func main() {
        let environment = ProcessInfo.processInfo.environment
        let fixtures = environment["FIXTURES"].flatMap(Bundle.init(path:))
        defer { _ = fixtures }
        setvbuf(stdout, nil, _IOLBF, 0)
        // macOS does not always produce a crash report for a command-line test.
        for number in [SIGTRAP, SIGSEGV, SIGBUS, SIGILL, SIGABRT] {
            signal(number) { number in
                var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 60)
                backtrace_symbols_fd(&frames, backtrace(&frames, 60), 1)
                signal(number, SIG_DFL)
                raise(number)
            }
        }
        if environment["APPLICATION"] == "1" {
            NotificationCenter.default.addObserver(forName: UIApplication.didFinishLaunchingNotification, object: nil, queue: nil) { _ in
                RunLoop.main.perform {
                    MainActor.assumeIsolated {
                        #if APP_TESTS
                        WordPressAuthenticator.initializeAuthenticator()
                        _ = ServiceLocator.stores
                        _ = ServiceLocator.pushNotesManager
                        #endif
                        UIViewController.presentSheetsLocally()
                        tests()
                    }
                }
            }
            #if APP_TESTS
            let delegate = "TestingAppDelegate"
            #else
            let delegate: String? = nil
            #endif
            UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, delegate)
        } else {
            tests()
            CFRunLoopRun()
        }
    }

    static func tests() {
        if CommandLine.arguments.contains("--filter") {
            Task { let _: Never = await Testing.__swiftPMEntryPoint() }
            return
        }
        // XCTest must run outside a task so tests can wait for work on the main actor.
        let suite = XCTestSuite(name: "selected")
        for name in (ProcessInfo.processInfo.environment["TEST_CLASSES"] ?? "").components(separatedBy: "\n") {
            if let type = NSClassFromString(name) as? XCTestCase.Type {
                suite.addTest(type.defaultTestSuite)
            }
        }
        print("Selected", suite.testCaseCount, "tests")
        suite.run()
        exit(suite.testRun?.totalFailureCount == 0 ? 0 : 1)
    }
}

// Sheets need a visible window to complete. Full-screen presentation gives the same callbacks off screen.
private extension UIViewController {
    @objc func presentLocally(_ controller: UIViewController, animated: Bool, completion: (() -> Void)?) {
        let style = controller.modalPresentationStyle
        if [.automatic, .pageSheet, .formSheet].contains(style), !(controller is UIAlertController) {
            controller.modalPresentationStyle = .overFullScreen
        }
        presentLocally(controller, animated: animated, completion: completion)
        controller.modalPresentationStyle = style
    }

    static func presentSheetsLocally() {
        guard let present = class_getInstanceMethod(self, #selector(present(_:animated:completion:))),
              let local = class_getInstanceMethod(self, #selector(presentLocally(_:animated:completion:))) else { return }
        method_exchangeImplementations(present, local)
    }
}
