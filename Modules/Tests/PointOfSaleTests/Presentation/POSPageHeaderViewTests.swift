import SwiftUI
import Testing
@testable import PointOfSale
import struct Yosemite.POSOrder

@MainActor
struct POSPageHeaderViewTests {
    private static let narrowSidebarWidth: CGFloat = 264
    nonisolated private static let ordersTitles = [
        "Orders", "Pedidos", "Bestellungen", "Commandes", "Bestellingen", "Beställningar", "Заказы", "Siparişler", "Pesanan", "注文"
    ]
    private static let resourceBundlesFromTestBundle: Void = {
        if let testBundlePath = ProcessInfo.processInfo.environment["XCTestBundlePath"] {
            setenv("PACKAGE_RESOURCE_BUNDLE_PATH", testBundlePath, 0)
        }
    }()

    init() {
        _ = Self.resourceBundlesFromTestBundle
    }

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

    @Test func test_title_when_it_does_not_fit_beside_the_controls_then_moves_below_them() throws {
        // Given
        let narrow = makeOrdersHeader(title: "Orders", isLoading: false, width: Self.narrowSidebarWidth)
        let wide = makeOrdersHeader(title: "Orders", isLoading: false, width: 600)

        // When
        let narrowTitle = try #require(renderedTitle(in: narrow))
        let wideTitle = try #require(renderedTitle(in: wide))

        // Then
        #expect(narrowTitle.frame.minY >= wideTitle.frame.maxY)
        #expect(narrowTitle.frame.minX < wideTitle.frame.minX)
    }

    @Test(arguments: ordersTitles, [DynamicTypeSize.large, .accessibility5])
    func test_title_when_pane_is_narrow_then_keeps_most_of_its_unconstrained_width(word: String, textSize: DynamicTypeSize) throws {
        // Given
        let narrow = makeOrdersHeader(title: word, isLoading: false, width: Self.narrowSidebarWidth, textSize: textSize)
        let unconstrained = makeOrdersHeader(title: word, isLoading: false, width: 1200, textSize: textSize)

        // When
        let narrowTitle = try #require(renderedTitle(in: narrow))
        let unconstrainedTitle = try #require(renderedTitle(in: unconstrained))

        // Then
        #expect(narrowTitle.frame.width >= unconstrainedTitle.frame.width * 0.8)
    }

    @Test(arguments: [CGFloat(264), 600])
    func test_title_when_layout_is_right_to_left_then_is_mirrored(width: CGFloat) throws {
        // Given
        let leftToRight = makeOrdersHeader(title: "الطلبات", isLoading: false, width: width)
        let rightToLeft = makeOrdersHeader(title: "الطلبات", isLoading: false, width: width, layoutDirection: .rightToLeft)

        // When
        let leftToRightTitle = try #require(renderedTitle(in: leftToRight))
        let rightToLeftTitle = try #require(renderedTitle(in: rightToLeft))

        // Then
        #expect(abs(rightToLeftTitle.frame.maxX - (width - leftToRightTitle.frame.minX)) < 1)
        #expect(rightToLeftTitle.frame.minY == leftToRightTitle.frame.minY)
    }

    @Test func test_orders_title_when_first_orders_arrive_then_keeps_its_frame() throws {
        // Given
        let ordersController = MockPOSOrderListController()
        let orderListModel = POSOrderListModel(ordersController: ordersController,
                                               refundController: MockPOSRefundController(),
                                               receiptSender: MockPOSReceiptSender(),
                                               refundSubmissionModel: POSRefundSubmissionModel())
        ordersController.ordersViewState = .loading([])
        let initialTitle = try #require(renderedLargestText(in: makeOrderList(model: orderListModel)))

        // When
        ordersController.ordersViewState = .loaded([POSOrderTestFactory.makeOrder()], hasMoreItems: false)
        let loadedTitle = try #require(renderedLargestText(in: makeOrderList(model: orderListModel)))

        // Then
        #expect(loadedTitle.frame == initialTitle.frame)
    }

    @Test(arguments: ["Receipt information", "カードリーダーの設定"])
    func test_title_when_several_words_do_not_fit_on_one_line_then_wraps_to_two_lines(text: String) throws {
        // Given
        let header = makeOrdersHeader(title: text, isLoading: false, width: 400)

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

    func makeOrdersHeader(title: String,
                          isLoading: Bool,
                          width: CGFloat,
                          textSize: DynamicTypeSize = .large,
                          layoutDirection: LayoutDirection = .leftToRight) -> some View {
        POSPageHeaderView(
            items: [.init(title: title, isSelected: true, isLoading: isLoading)],
            backButtonConfiguration: .init(state: .enabled, action: {}, buttonIcon: "xmark"),
            keepsTitleWhole: true,
            trailingContent: { POSPageHeaderActionButton(systemName: "magnifyingglass", title: "Search") {} }
        )
        .environment(\.layoutDirection, layoutDirection)
        .frame(width: width)
        .environment(\.horizontalSizeClass, .regular)
        .dynamicTypeSize(textSize)
    }

    func makeOrderList(model: POSOrderListModel) -> some View {
        POSOrderListView(isSearching: .constant(false), searchTerm: .constant(""), onClose: {})
            .environment(model)
            .frame(width: Self.narrowSidebarWidth, height: 600)
            .environment(\.horizontalSizeClass, .regular)
    }

    func renderedTitle(in header: some View) -> RenderedTitle? {
        renderedTexts(in: header).max { $0.glyphCount < $1.glyphCount }
    }

    func renderedLargestText(in view: some View) -> RenderedTitle? {
        renderedTexts(in: view).max { $0.frame.height < $1.frame.height }
    }

    func renderedTexts(in view: some View) -> [RenderedTitle] {
        let recorder = TitleRecorder()
        _ = ImageRenderer(content: view.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            GeometryReader { proxy in
                recorder.record(layouts.map { makeRenderedTitle(layout: $0.layout, origin: proxy[$0.origin]) })
            }
        }).uiImage
        return recorder.titles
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
