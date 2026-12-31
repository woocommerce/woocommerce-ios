import SwiftUI
import Testing
@testable import PointOfSale

struct POSModalStyleTests {
    private let roomySize = CGSize(width: 1300, height: 1000)

    @Test(arguments: [(POSModalSize.small, CGFloat(520)), (.medium, 660), (.large, 896)])
    func test_cardFrame_when_default_text_size_then_uses_design_system_width(size: POSModalSize, expectedWidth: CGFloat) {
        // When
        let frame = POSModalCardFrame(size: size, height: .hug, sizeCategory: .large, availableSize: roomySize)

        // Then
        #expect(frame.width == expectedWidth)
    }

    @Test(arguments: [(ContentSizeCategory.small, CGFloat(660)), (.extraExtraLarge, 742.5)])
    func test_cardFrame_when_text_size_changes_then_grows_but_never_shrinks_width(sizeCategory: ContentSizeCategory, expectedWidth: CGFloat) {
        // When
        let frame = POSModalCardFrame(size: .medium, height: .hug, sizeCategory: sizeCategory, availableSize: roomySize)

        // Then
        #expect(frame.width == expectedWidth)
    }

    @Test func test_cardFrame_when_accessibility_text_size_then_fills_available_space() {
        // When
        let frame = POSModalCardFrame(size: .small, height: .fixed, sizeCategory: .accessibilityLarge, availableSize: roomySize)

        // Then
        #expect(frame.width == roomySize.width)
        #expect(frame.height == roomySize.height)
    }

    @Test func test_cardFrame_when_available_space_is_smaller_then_clamps_both_axes() {
        // Given
        let availableSize = CGSize(width: 788, height: 600)

        // When
        let frame = POSModalCardFrame(size: .large, height: .fixed, sizeCategory: .large, availableSize: availableSize)

        // Then
        #expect(frame.width == 788)
        #expect(frame.height == 600)
    }

    @Test func test_cardFrame_when_fixed_then_keeps_one_height() {
        // When
        let frame = POSModalCardFrame(size: .medium, height: .fixed, sizeCategory: .large, availableSize: roomySize)

        // Then
        #expect(frame.height == 656)
    }

    @Test func test_cardFrame_when_hug_then_fits_content() {
        // When
        let frame = POSModalCardFrame(size: .medium, height: .hug, sizeCategory: .large, availableSize: roomySize)

        // Then
        #expect(frame.height == nil)
    }

    @MainActor
    @Test func test_presets_then_follow_design_system_size_and_height() {
        // Then
        #expect(POSModalStyle.pinApproval.size == .small)
        #expect(POSModalStyle.pinApproval.height == .hug)
        #expect(POSModalStyle.pinSetup.size == .medium)
        #expect(POSModalStyle.pinSetup.height == .fixed)
        #expect(POSModalStyle.dialog == POSModalStyle(size: .medium, height: .hug, header: .none, compactStyle: .dialog))
        #expect(POSModalStyle.paymentMethodsSheet == POSModalStyle(size: .medium, height: .hug, header: .none, compactStyle: .bottomSheet))
        #expect(POSModalStyle.informationSheet == POSModalStyle(size: .large, height: .hug, header: .none, compactStyle: .bottomSheet))
        #expect(POSModalStyle.cardReaderConnection.size == .medium)
        #expect(POSModalStyle.cardReaderConnection.height == .fixed)
        #expect(POSModalStyle.cardPaymentsOnboarding.size == .medium)
        #expect(POSModalStyle.barcodeScannerSetup.size == .medium)
        #expect(POSModalStyle.receiptPrinterSetup.size == .medium)
        #expect(POSModalStyle.barcodeScannerSetup.height == .hug)
        #expect(POSModalStyle.receiptPrinterSetup.height == .fixed)
    }

    @Test(arguments: [(UIUserInterfaceIdiom.phone, POSModalCompactStyle.bottomSheet), (.pad, .fullScreen())])
    func test_pinApproval_when_compact_then_is_a_bottom_sheet_only_on_phone(idiom: UIUserInterfaceIdiom, expectedStyle: POSModalCompactStyle) {
        // When
        let style = POSModalStyle.pinApproval(for: idiom)

        // Then
        #expect(style == POSModalStyle(size: .small, height: .hug, header: .untitled, compactStyle: expectedStyle))
    }

    @MainActor
    @Test func test_cardFrame_when_hug_card_holds_a_scroll_view_then_fits_the_content_height() {
        // Given
        let card = ScrollView { Color.clear.frame(height: 120) }
            .posModalCardFrame(style: .dialog, availableSize: roomySize)

        // When
        let size = UIHostingController(rootView: card).sizeThatFits(in: roomySize)

        // Then
        #expect(size.height == 120)
    }

    @MainActor
    @Test func test_cardFrame_when_hug_content_is_taller_than_available_space_then_caps_at_available_height() {
        // Given
        let card = ScrollView { Color.clear.frame(height: 2000) }
            .posModalCardFrame(style: .dialog, availableSize: roomySize)

        // When
        let size = UIHostingController(rootView: card).sizeThatFits(in: roomySize)

        // Then
        #expect(size.height == roomySize.height)
    }
}
