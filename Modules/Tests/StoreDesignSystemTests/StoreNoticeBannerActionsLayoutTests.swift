import SwiftUI
import Testing
import UIKit
@testable import StoreDesignSystem

@MainActor
@Suite struct StoreNoticeBannerActionsLayoutTests {
    private let actions = StoreNoticeBannerActions(actionTitle: "Contact support",
                                                   action: {},
                                                   prominentActionTitle: "Troubleshoot",
                                                   prominentAction: {},
                                                   tone: .error)

    private func size(of view: some View, width: CGFloat) -> CGSize {
        // A fixed text size keeps the widths meaningful whatever the simulator's Dynamic Type setting is.
        UIHostingController(rootView: view.dynamicTypeSize(.large))
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    private var buttonHeight: CGFloat {
        size(of: StoreButton("Troubleshoot", action: {}), width: .greatestFiniteMagnitude).height
    }

    @Test func test_two_actions_when_they_fit_side_by_side_then_stay_on_one_row() {
        // Given
        let width: CGFloat = 600

        // When
        let sut = size(of: actions, width: width)

        // Then
        #expect(abs(sut.height - buttonHeight) < 0.5)
        #expect(sut.width < width)
    }

    @Test func test_two_actions_when_too_narrow_for_one_row_then_stack_full_width_without_wrapping() {
        // Given wide enough for each button alone, too narrow for both side by side
        let width: CGFloat = 200

        // When
        let sut = size(of: actions, width: width)

        // Then
        #expect(abs(sut.height - (2 * buttonHeight + StoreSpacing.s3)) < 0.5)
        #expect(sut.width == width)
    }
}
