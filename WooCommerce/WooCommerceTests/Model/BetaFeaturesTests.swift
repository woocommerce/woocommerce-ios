import XCTest
import Storage
@testable import WooCommerce

final class BetaFeaturesTests: XCTestCase {
    var appSettings: GeneralAppSettingsStorage!

    override func setUpWithError() throws {
        appSettings = GeneralAppSettingsStorage(fileStorage: MockInMemoryStorage())
    }

    override func tearDownWithError() throws {
        appSettings = nil
    }

    func test_beta_feature_reads_its_default_value() {
        let enabled = appSettings.betaFeatureEnabled(.posLocalCatalog)
        XCTAssertEqual(enabled, true)
    }

    func test_beta_feature_saves_value() throws {
        try appSettings.setBetaFeatureEnabled(.posLocalCatalog, enabled: false)
        let enabled = appSettings.betaFeatureEnabled(.posLocalCatalog)
        XCTAssertEqual(enabled, false)
    }

    func test_beta_feature_binding_reads_and_writes_value() {
        let enabledBinding = appSettings.betaFeatureEnabledBinding(.posLocalCatalog)
        XCTAssertEqual(enabledBinding.wrappedValue, true)
        enabledBinding.wrappedValue = false
        let enabled = appSettings.betaFeatureEnabled(.posLocalCatalog)
        XCTAssertEqual(enabled, false)
    }
}
