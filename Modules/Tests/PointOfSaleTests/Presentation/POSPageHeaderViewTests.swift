import SwiftUI
import Testing
@testable import PointOfSale

@MainActor
struct POSPageHeaderViewTests {
    private static let narrowSidebarWidth: CGFloat = 264
    private static let ordersTitles = [
        "Orders", "Pedidos", "Bestellungen", "Commandes", "Bestellingen", "Beställningar", "Заказы", "Siparişler", "Pesanan"
    ]

    @Test(arguments: ordersTitles, [DynamicTypeSize.large, .accessibility5])
    func test_title_when_one_word_does_not_fit_beside_the_controls_then_stays_whole_on_one_line(word: String, textSize: DynamicTypeSize) throws {
        for isLoading in [false, true] {
            // Given
            let header = makeOrdersHeader(title: word, isLoading: isLoading, width: Self.narrowSidebarWidth, textSize: textSize)

            // When
            let title = try #require(renderedTitle(in: header))

            // Then
            #expect(title.lineCount == 1)
            #expect(!title.isTruncated)
        }
    }

    @Test(arguments: ordersTitles, [CGFloat(264), 287, 292])
    func test_title_when_loading_starts_then_keeps_its_frame(word: String, width: CGFloat) throws {
        // Given
        let loaded = makeOrdersHeader(title: word, isLoading: false, width: width)
        let loading = makeOrdersHeader(title: word, isLoading: true, width: width)

        // When
        let loadedTitle = try #require(renderedTitle(in: loaded))
        let loadingTitle = try #require(renderedTitle(in: loading))

        // Then
        #expect(loadingTitle.frame == loadedTitle.frame)
    }

    @Test(arguments: ordersTitles)
    func test_title_when_controls_grow_with_text_size_then_does_not_shrink(word: String) throws {
        for isLoading in [false, true] {
            // Given
            let regular = makeOrdersHeader(title: word, isLoading: isLoading, width: Self.narrowSidebarWidth)
            let enlarged = makeOrdersHeader(title: word, isLoading: isLoading, width: Self.narrowSidebarWidth, textSize: .accessibility5)

            // When
            let regularTitle = try #require(renderedTitle(in: regular))
            let enlargedTitle = try #require(renderedTitle(in: enlarged))

            // Then
            #expect(enlargedTitle.frame.width >= regularTitle.frame.width)
        }
    }

    @Test func test_title_when_it_shrinks_beside_the_controls_then_does_not_squeeze_the_back_button() throws {
        // Given
        let narrow = makeOrdersHeader(title: "Orders", isLoading: false, width: 287)
        let wide = makeOrdersHeader(title: "Orders", isLoading: false, width: 600)

        // When
        let narrowTitle = try #require(renderedTitle(in: narrow))
        let wideTitle = try #require(renderedTitle(in: wide))

        // Then
        #expect(narrowTitle.frame.width < wideTitle.frame.width)
        #expect(narrowTitle.frame.minX == wideTitle.frame.minX)
    }

    @Test func test_title_when_page_actions_can_collapse_then_stays_beside_them() {
        // Given
        let actions = POSPageActions(primary: .init(id: "refund", title: "Rückerstattung veranlassen", accessibilityHint: "", action: {}),
                                     secondary: [.init(id: "email", title: "Email", accessibilityHint: "", action: {})])
        let makeHeader = { (width: CGFloat) in
            POSPageHeaderView(title: "#251", trailingContent: { POSPageHeaderActions(actions: actions) })
                .frame(width: width)
                .environment(\.horizontalSizeClass, .regular)
        }

        // When
        let narrowHeight = height(of: makeHeader(300))
        let wideHeight = height(of: makeHeader(900))

        // Then
        #expect(narrowHeight == wideHeight)
    }

    @Test(arguments: ["Receipt information", "カードリーダーの設定"])
    func test_title_when_several_words_do_not_fit_on_one_line_then_wraps_to_two_lines(text: String) throws {
        // Given
        let header = makeOrdersHeader(title: text, isLoading: nil, width: 400)

        // When
        let title = try #require(renderedTitle(in: header))

        // Then
        #expect(title.lineCount == 2)
        #expect(!title.isTruncated)
    }
}

private extension POSPageHeaderViewTests {
    struct RenderedTitle {
        let frame: CGRect
        let lineCount: Int
        let isTruncated: Bool
        let glyphCount: Int
    }

    func makeOrdersHeader(title: String, isLoading: Bool?, width: CGFloat, textSize: DynamicTypeSize = .large) -> some View {
        POSPageHeaderView(
            title: title,
            isLoading: isLoading,
            backButtonConfiguration: .init(state: .enabled, action: {}, buttonIcon: "xmark"),
            trailingContent: { POSPageHeaderActionButton(systemName: "magnifyingglass", title: "Search") {} }
        )
        .frame(width: width)
        .environment(\.horizontalSizeClass, .regular)
        .dynamicTypeSize(textSize)
    }

    func height(of view: some View) -> CGFloat? {
        ImageRenderer(content: view).uiImage?.size.height
    }

    func renderedTitle(in header: some View) -> RenderedTitle? {
        let recorder = TitleRecorder()
        _ = ImageRenderer(content: header.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            GeometryReader { proxy in
                recorder.record(layouts.map { makeRenderedTitle(layout: $0.layout, origin: proxy[$0.origin]) })
            }
        }).uiImage
        return recorder.titles.max { $0.glyphCount < $1.glyphCount }
    }

    func makeRenderedTitle(layout: Text.Layout, origin: CGPoint) -> RenderedTitle {
        let bounds = layout.reduce(CGRect.null) { $0.union($1.typographicBounds.rect) }
        return RenderedTitle(frame: bounds.offsetBy(dx: origin.x, dy: origin.y),
                             lineCount: layout.count,
                             isTruncated: layout.isTruncated,
                             glyphCount: layout.reduce(0) { count, line in count + line.reduce(0) { $0 + $1.count } })
    }

    @MainActor
    final class TitleRecorder {
        private(set) var titles: [RenderedTitle] = []

        func record(_ titles: [RenderedTitle]) -> some View {
            self.titles = titles
            return Color.clear
        }
    }
}
