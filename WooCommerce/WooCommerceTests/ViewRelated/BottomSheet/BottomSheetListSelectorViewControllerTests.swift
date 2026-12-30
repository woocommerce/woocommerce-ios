import Testing
import UIKit
@testable import WooCommerce

@MainActor
final class BottomSheetListSelectorViewControllerTests {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 800, height: 800))

    @Test func test_viewDidLayoutSubviews_when_laid_out_then_preferredContentSize_matches_content() {
        defer { cleanUp() }

        // Given
        let container = ResizingContainerViewController(child: makeListSelector(), widths: [400])

        // When
        show(container)

        // Then
        let child = container.child
        #expect(child.contentSize.height > 0)
        #expect(child.preferredContentSize == child.contentSize)
    }

    @Test func test_viewDidLayoutSubviews_when_container_resizes_on_every_size_change_then_does_not_recurse() {
        defer { cleanUp() }

        // Given
        // Like an iPad popover, the container lays out the list again as soon as its preferred size changes. The width never settles.
        let container = ResizingContainerViewController(child: makeListSelector(), widths: [400, 380])

        // When
        show(container)

        // Then
        #expect(container.deepestNestedSizeChange == 1)
    }

    @Test func test_viewDidLayoutSubviews_when_width_changes_later_then_updates_preferredContentSize() {
        defer { cleanUp() }

        // Given
        let container = ResizingContainerViewController(child: makeListSelector(), widths: [400])
        show(container)
        let initialSize = container.child.preferredContentSize

        // When
        container.widths = [250]
        container.child.view.frame.size.width = 250
        container.child.view.layoutIfNeeded()

        // Then
        #expect(container.child.preferredContentSize.width == 250)
        #expect(container.child.preferredContentSize.height > initialSize.height)
    }
}

private extension BottomSheetListSelectorViewControllerTests {
    typealias ListSelector = BottomSheetListSelectorViewController<ProductTypeBottomSheetListSelectorCommand,
                                                                   BottomSheetProductType,
                                                                   ImageAndTitleAndTextTableViewCell>

    func makeListSelector() -> ListSelector {
        let command = ProductTypeBottomSheetListSelectorCommand(
            source: .creationForm,
            subscriptionProductsEligibilityChecker: MockWooSubscriptionProductsEligibilityChecker(isEligible: false)
        ) { _ in }
        return ListSelector(viewProperties: BottomSheetListSelectorViewProperties(subtitle: "Select a product type"),
                            command: command,
                            onDismiss: nil)
    }

    func show(_ container: UIViewController) {
        window.rootViewController = container
        window.isHidden = false
        window.layoutIfNeeded()
    }

    func cleanUp() {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Resizes and lays out the list immediately when the list's preferred size changes, cycling through the given widths.
    final class ResizingContainerViewController: UIViewController {
        let child: ListSelector
        private(set) var deepestNestedSizeChange = 0

        var widths: [CGFloat]
        private var sizeChangeCount = 0
        private var nestedSizeChanges = 0
        /// Stops a runaway loop before it overflows the stack, so that the test fails instead of crashing.
        private let maximumNestedSizeChanges = 10

        init(child: ListSelector, widths: [CGFloat]) {
            self.child = child
            self.widths = widths
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            addChild(child)
            child.view.autoresizingMask = []
            child.view.frame = CGRect(x: 0, y: 0, width: widths[0], height: 600)
            view.addSubview(child.view)
            child.didMove(toParent: self)
        }

        override func preferredContentSizeDidChange(forChildContentContainer container: UIContentContainer) {
            super.preferredContentSizeDidChange(forChildContentContainer: container)
            nestedSizeChanges += 1
            defer { nestedSizeChanges -= 1 }
            deepestNestedSizeChange = max(deepestNestedSizeChange, nestedSizeChanges)
            guard nestedSizeChanges < maximumNestedSizeChanges else {
                return
            }

            sizeChangeCount += 1
            child.view.frame.size.width = widths[sizeChangeCount % widths.count]
            child.view.layoutIfNeeded()
        }
    }
}
