import Experiments
import Testing
@testable import WooCommerce

struct POSRolesFeatureFlagServiceTests {
    @Test func test_roles_when_no_saved_remote_or_override_then_enabled_by_default() {
        // Given
        let sut = POSRolesFeatureFlagService(base: DefaultFeatureFlagService(), remoteValueAtLaunch: nil,
                                            overrideValue: { nil }, siteID: { 123 }, hasPINs: { _ in false })

        // When / Then
        #expect(sut.isFeatureFlagEnabled(.pointOfSaleRoles))
    }

    @Test func test_roles_when_remote_is_false_then_disables_enabled_build_default_without_pins() {
        // Given
        let sut = POSRolesFeatureFlagService(base: DefaultFeatureFlagService(), remoteValueAtLaunch: false,
                                            overrideValue: { nil }, siteID: { 123 }, hasPINs: { _ in false })

        // When / Then
        #expect(!sut.isFeatureFlagEnabled(.pointOfSaleRoles))
    }

    @Test(arguments: [true, false], [true, false])
    func test_roles_when_pins_exist_then_returns_true_without_reading_flag(remote: Bool, overrideValue: Bool) {
        // Given
        let base = MockFeatureFlagService()
        base.onRead = { _ in Issue.record("The build flag must not be read with PINs") }
        let sut = POSRolesFeatureFlagService(base: base, remoteValueAtLaunch: remote,
                                            overrideValue: { Issue.record("The override must not be read with PINs"); return overrideValue },
                                            siteID: { 123 }, hasPINs: { _ in true })

        // When / Then
        #expect(sut.isFeatureFlagEnabled(.pointOfSaleRoles))
    }

    @Test(arguments: [true, false], [true, false])
    func test_roles_when_override_exists_then_overrides_remote(overrideValue: Bool, remote: Bool) {
        // Given
        let sut = POSRolesFeatureFlagService(base: MockFeatureFlagService(), remoteValueAtLaunch: remote,
                                            overrideValue: { overrideValue }, siteID: { 123 }, hasPINs: { _ in false })

        // When / Then
        #expect(sut.isFeatureFlagEnabled(.pointOfSaleRoles) == overrideValue)
    }

    @Test(arguments: [true, false], [true, false])
    func test_roles_when_remote_exists_then_overrides_build(remote: Bool, build: Bool) {
        // Given
        let base = MockFeatureFlagService()
        base.isFeatureFlagEnabledReturnValue[.pointOfSaleRoles] = build
        let sut = POSRolesFeatureFlagService(base: base, remoteValueAtLaunch: remote,
                                            overrideValue: { nil }, siteID: { 123 }, hasPINs: { _ in false })

        // When / Then
        #expect(sut.isFeatureFlagEnabled(.pointOfSaleRoles) == remote)
    }

    @Test(arguments: [true, false])
    func test_roles_when_no_override_or_remote_then_uses_build(build: Bool) {
        // Given
        let base = MockFeatureFlagService()
        base.isFeatureFlagEnabledReturnValue[.pointOfSaleRoles] = build
        let sut = POSRolesFeatureFlagService(base: base, remoteValueAtLaunch: nil,
                                            overrideValue: { nil }, siteID: { nil }, hasPINs: { _ in Issue.record("No site selected"); return true })

        // When / Then
        #expect(sut.isFeatureFlagEnabled(.pointOfSaleRoles) == build)
    }

    @Test func test_roles_when_store_changes_then_uses_selected_stores_pins() {
        // Given
        var siteID: Int64 = 123
        let sut = POSRolesFeatureFlagService(base: MockFeatureFlagService(), remoteValueAtLaunch: false,
                                            overrideValue: { nil }, siteID: { siteID }, hasPINs: { $0 == 123 })

        // When / Then
        #expect(sut.isFeatureFlagEnabled(.pointOfSaleRoles))
        siteID = 456
        #expect(!sut.isFeatureFlagEnabled(.pointOfSaleRoles))
        siteID = 123
        #expect(sut.isFeatureFlagEnabled(.pointOfSaleRoles))
    }

    @Test func test_other_flags_when_pins_exist_then_delegate_to_base() {
        // Given
        let base = MockFeatureFlagService(isPointOfSaleEnabled: false)
        let sut = POSRolesFeatureFlagService(base: base, remoteValueAtLaunch: true,
                                            overrideValue: { Issue.record("Unrelated flag"); return true },
                                            siteID: { Issue.record("Unrelated flag"); return 123 }, hasPINs: { _ in true })

        // When / Then
        #expect(!sut.isFeatureFlagEnabled(.pointOfSale))
        base.isPointOfSaleEnabled = true
        #expect(sut.isFeatureFlagEnabled(.pointOfSale))
    }
}
