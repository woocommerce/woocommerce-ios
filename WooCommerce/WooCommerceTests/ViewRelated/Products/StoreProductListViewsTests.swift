import Kingfisher
import Testing
import UIKit
import Yosemite
@testable import WooCommerce

@MainActor
@Suite(.serialized)
struct StoreProductListViewsTests {
    private let viewModel = ProductsTabProductViewModel(product: Product.fake().copy(name: "Hoodie").toListItem())

    // MARK: - Cell

    @Test
    func test_cell_when_selected_or_highlighted_then_uses_selected_appearance() {
        // Given: the iPad split view highlights the open product through table selection
        let cell = makeCell()
        cell.configure(viewModel: viewModel, showsDivider: true, isChecked: nil)

        // When / Then
        cell.setSelected(true, animated: false)
        cell.updateConfiguration(using: cell.configurationState)
        #expect(cell.usesSelectedAppearance)

        cell.setSelected(false, animated: false)
        cell.setHighlighted(true, animated: false)
        cell.updateConfiguration(using: cell.configurationState)
        #expect(cell.usesSelectedAppearance)
    }

    @Test
    func test_cell_when_placeholder_is_selected_then_does_not_use_selected_appearance() {
        // Given: a loading row is not a product, so it never shows the selection tint
        let cell = makeCell()
        cell.configurePlaceholder()

        // When
        cell.setSelected(true, animated: false)
        cell.updateConfiguration(using: cell.configurationState)

        // Then
        #expect(!cell.usesSelectedAppearance)
    }

    @Test
    func test_cell_when_placeholder_then_hides_it_from_accessibility_and_interaction() {
        // Given: a reused product cell, so stale identifiers must not leak into the skeleton
        let cell = makeCell()
        cell.configure(viewModel: viewModel, showsDivider: true, isChecked: nil)

        // When
        cell.configurePlaceholder()

        // Then
        #expect(cell.accessibilityElementsHidden)
        #expect(!cell.isUserInteractionEnabled)
        #expect(cell.accessibilityIdentifier == nil)
    }

    @Test
    func test_cell_when_placeholder_is_reconfigured_as_product_then_restores_accessibility() {
        // Given
        let cell = makeCell()
        cell.configurePlaceholder()

        // When
        cell.configure(viewModel: viewModel, showsDivider: false, isChecked: nil)

        // Then: UI tests look products up by name
        #expect(!cell.accessibilityElementsHidden)
        #expect(cell.isUserInteractionEnabled)
        #expect(cell.accessibilityIdentifier == "Hoodie")
    }

    @Test
    func test_cell_when_checked_in_select_mode_then_exposes_the_selected_trait() {
        // Given: select mode does not use table selection, so VoiceOver relies on the check
        let cell = makeCell()

        // When
        cell.configure(viewModel: viewModel, showsDivider: true, isChecked: true)

        // Then
        #expect(cell.accessibilityTraits.contains(.selected))

        // When: the row is unchecked, or select mode ends
        cell.configure(viewModel: viewModel, showsDivider: true, isChecked: false)
        let uncheckedTraits = cell.accessibilityTraits
        cell.configure(viewModel: viewModel, showsDivider: true, isChecked: nil)

        // Then
        #expect(!uncheckedTraits.contains(.selected))
        #expect(!cell.accessibilityTraits.contains(.selected))
    }

    @Test
    func test_cell_when_used_as_search_result_then_registers_and_configures_the_cell() throws {
        // Given
        let tableView = UITableView()
        StoreProductListTableViewCell.register(for: tableView)

        // When
        let cell = try #require(tableView.dequeueReusableCell(withIdentifier: StoreProductListTableViewCell.reuseIdentifier)
                                as? StoreProductListTableViewCell)
        cell.configureCell(searchModel: viewModel)

        // Then: search results are never in select mode
        #expect(cell.accessibilityIdentifier == "Hoodie")
        #expect(!cell.accessibilityTraits.contains(.selected))
    }

    // MARK: - Row thumbnail

    @Test
    func test_row_when_image_is_http_then_downloads_over_https_and_keeps_http_cache_key() throws {
        // Given: ATS blocks `http` image URLs, which some stores return
        let row = makeRow(imageSrc: "http://example.com/hoodie.jpg?w=100")

        // When
        let resource = try #require(row.imageResource)

        // Then: same cache key as the legacy list, so cached images are shared
        #expect(resource.downloadURL.absoluteString == "https://example.com/hoodie.jpg?w=100")
        #expect(resource.cacheKey == "http://example.com/hoodie.jpg?w=100")
    }

    @Test
    func test_row_when_image_is_https_then_keeps_the_url() throws {
        // Given
        let row = makeRow(imageSrc: "https://example.com/hoodie.jpg")

        // When
        let resource = try #require(row.imageResource)

        // Then
        #expect(resource.downloadURL.absoluteString == "https://example.com/hoodie.jpg")
        #expect(resource.cacheKey == "https://example.com/hoodie.jpg")
    }

    @Test
    func test_row_when_image_src_is_empty_then_has_no_image_resource() {
        // Given
        let row = makeRow(imageSrc: "")

        // Then: same as the legacy list, so the placeholder shows
        #expect(row.imageResource == nil)
        #expect(DefaultImageService.imageResource(from: "") == nil)
    }

    @Test
    func test_row_when_product_has_no_image_then_has_no_image_resource() {
        // Given
        let row = StoreProductListRow(viewModel: viewModel, isSelected: false, isChecked: nil, showsDivider: true)

        // Then
        #expect(row.imageResource == nil)
    }

    // MARK: - Error banner

    @Test
    func test_error_banner_when_toggled_then_flips_expansion_and_asks_to_remeasure() {
        // Given: the banner starts expanded so the merchant sees the troubleshooting actions
        var remeasureCount = 0
        let banner = StoreProductListErrorBannerView(error: URLError(.notConnectedToInternet),
                                                     onExpandedStateChange: { remeasureCount += 1 },
                                                     onTroubleshoot: {},
                                                     onContactSupport: {})
        #expect(banner.isExpanded)

        // When
        banner.toggleExpanded()

        // Then: the table header height depends on the banner, so the controller must re-measure
        #expect(!banner.isExpanded)
        #expect(remeasureCount == 1)

        // When
        banner.toggleExpanded()

        // Then
        #expect(banner.isExpanded)
        #expect(remeasureCount == 2)
    }

    @Test
    func test_error_banner_when_pinned_in_a_container_then_Auto_Layout_measures_its_height() {
        // Given: the table header pins the banner by constraints and measures with systemLayoutSizeFitting
        let banner = StoreProductListErrorBannerView(error: URLError(.notConnectedToInternet),
                                                     onExpandedStateChange: {},
                                                     onTroubleshoot: {},
                                                     onContactSupport: {})
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 0))
        container.addSubview(banner)
        container.pinSubviewToAllEdges(banner)

        // When
        let size = container.systemLayoutSizeFitting(CGSize(width: 390, height: 0),
                                                     withHorizontalFittingPriority: .required,
                                                     verticalFittingPriority: .defaultLow)

        // Then
        #expect(!banner.translatesAutoresizingMaskIntoConstraints)
        #expect(size.height > 0)
    }
}

private extension StoreProductListViewsTests {
    func makeCell() -> StoreProductListTableViewCell {
        StoreProductListTableViewCell(style: .default, reuseIdentifier: StoreProductListTableViewCell.reuseIdentifier)
    }

    func makeRow(imageSrc: String) -> StoreProductListRow {
        let product = Product.fake().copy(images: [ProductImage.fake().copy(src: imageSrc)])
        return StoreProductListRow(viewModel: ProductsTabProductViewModel(product: product.toListItem()),
                                   isSelected: false,
                                   isChecked: nil,
                                   showsDivider: true)
    }
}
