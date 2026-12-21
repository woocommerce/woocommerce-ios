import SwiftUI
import Testing
@testable import PointOfSale

@MainActor
struct POSPageHeaderViewTests {
    private let portraitIPadMiniSidebarWidth: CGFloat = 264

    @Test(arguments: ["Orders", "Pedidos", "Bestellungen", "Commandes", "Bestellingen", "Beställningar", "Заказы", "Siparişler", "Pesanan"])
    func test_title_when_one_word_is_wider_than_the_narrow_header_then_stays_whole_on_one_line(word: String) throws {
        // Given
        let header = makeHeader(title: word, width: portraitIPadMiniSidebarWidth)

        // When
        let title = try #require(titleLayout(in: header))

        // Then
        #expect(title.count == 1)
        #expect(!title.isTruncated)
    }

    @Test(arguments: ["Receipt information", "カードリーダーの設定"])
    func test_title_when_several_words_do_not_fit_on_one_line_then_wraps_to_two_lines(text: String) throws {
        // Given
        let header = makeHeader(title: text, width: 400)

        // When
        let title = try #require(titleLayout(in: header))

        // Then
        #expect(title.count == 2)
        #expect(!title.isTruncated)
    }
}

private extension POSPageHeaderViewTests {
    func makeHeader(title: String, width: CGFloat) -> some View {
        POSPageHeaderView(
            title: title,
            backButtonConfiguration: .init(state: .enabled, action: {}, buttonIcon: "xmark"),
            trailingContent: { Color.clear.frame(width: 56, height: 56) }
        )
        .frame(width: width)
        .environment(\.horizontalSizeClass, .regular)
    }

    func titleLayout(in header: some View) -> Text.Layout? {
        let recorder = TextLayoutRecorder()
        let renderer = ImageRenderer(content: header.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            recorder.record(layouts.map(\.layout))
        })
        _ = renderer.uiImage
        return recorder.layouts.max { glyphCount(in: $0) < glyphCount(in: $1) }
    }

    func glyphCount(in layout: Text.Layout) -> Int {
        layout.reduce(0) { count, line in
            count + line.reduce(0) { $0 + $1.count }
        }
    }
}

@MainActor
private final class TextLayoutRecorder {
    private(set) var layouts: [Text.Layout] = []

    func record(_ layouts: [Text.Layout]) -> some View {
        self.layouts = layouts
        return Color.clear
    }
}
