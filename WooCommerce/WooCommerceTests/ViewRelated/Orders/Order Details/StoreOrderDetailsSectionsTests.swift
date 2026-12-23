import Foundation
import Testing
import Yosemite
import YosemiteTestHelpers
@testable import WooCommerce

@MainActor
struct StoreOrderDetailsSectionsTests {
    private let storageManager = MockStorageManager()

    @Test
    func test_storeSections_when_sections_are_loaded_then_first_section_has_summary_row_without_header() throws {
        // Given
        let order = MockOrders().sampleOrderWithItems()
        let dataSource = makeDataSource(order: order)
        dataSource.currentSiteStatuses = [OrderStatus(name: "In the works", siteID: order.siteID, slug: order.status.rawValue, total: 1)]

        // When
        let sections = dataSource.storeSections()

        // Then
        let summarySection = try #require(sections.first)
        #expect(summarySection.header == nil)
        #expect(summarySection.rows.map(\.indexPath) == [IndexPath(row: 0, section: 0)])
        let row = try #require(summarySection.rows.first)
        switch row.content {
        case .summary(let viewModel):
            #expect(viewModel.presentation.title == "In the works")
            #expect(viewModel.isEditButtonVisible)
        }
    }

    @Test
    func test_storeSections_when_section_has_two_column_header_then_maps_it_to_caption() throws {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())
        let productsIndex = try #require(dataSource.sections.firstIndex { $0.category == .products })

        // When
        let sections = dataSource.storeSections()

        // Then
        #expect(sections[productsIndex].header == .caption(OrderDetailsDataSource.Title.products))
    }

    @Test
    func test_storeSections_when_section_has_primary_header_then_maps_it_to_title() throws {
        // Given
        let orderWithoutLabels = MockOrders().sampleOrderWithItems()
        let shippingLabel = ShippingLabel.fake().copy(siteID: orderWithoutLabels.siteID, orderID: orderWithoutLabels.orderID, shipmentID: "0")
        let order = orderWithoutLabels.copy(shippingLabels: [shippingLabel])
        storageManager.performAndSave({ storage in
            let storageOrder = storage.insertNewObject(ofType: StorageOrder.self)
            storageOrder.update(with: order)
            let storageShippingLabel = storage.insertNewObject(ofType: StorageShippingLabel.self)
            storageShippingLabel.update(with: shippingLabel)
            storageShippingLabel.order = storageOrder
        }, completion: {}, on: .main)
        let dataSource = makeDataSource(order: order)
        let shippingLabelIndex = try #require(dataSource.sections.firstIndex { $0.category == .shippingLabel })
        let title = try #require(dataSource.sections[shippingLabelIndex].title)

        // When
        let sections = dataSource.storeSections()

        // Then
        #expect(sections[shippingLabelIndex].header == .title(title))
    }

    @Test
    func test_storeSections_when_sections_are_loaded_then_keeps_table_section_and_row_positions() {
        // Given
        let dataSource = makeDataSource(order: MockOrders().sampleOrderWithItems())

        // When
        let sections = dataSource.storeSections()

        // Then
        #expect(sections.map(\.id) == Array(dataSource.sections.indices))
        for section in sections {
            for row in section.rows {
                #expect(row.indexPath.section == section.id)
                #expect(dataSource.sections[section.id].rows.indices.contains(row.indexPath.row))
            }
        }
    }
}

private extension StoreOrderDetailsSectionsTests {
    func makeDataSource(order: Order) -> OrderDetailsDataSource {
        let dataSource = OrderDetailsDataSource(order: order,
                                                storageManager: storageManager,
                                                cardPresentPaymentsConfiguration: CardPresentPaymentsConfiguration(country: .US),
                                                receiptEligibilityUseCase: MockReceiptEligibilityUseCase())
        dataSource.configureResultsControllers { }
        dataSource.reloadSections()
        return dataSource
    }
}
