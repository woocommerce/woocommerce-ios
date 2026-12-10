import Testing
@testable import PointOfSale

@MainActor
struct POSExternalViewContextTests {
    @Test(arguments: POSLocalRole.allCases)
    func test_store_page_access_when_protected_then_only_admin_can_open_the_page(role: POSLocalRole) {
        // Given
        let session = MockPOSAccessSession(currentStaff: role.staff)
        let sut = POSExternalViewContext(session: session)

        // Then
        #expect(sut.canOpenAuthenticatedStorePage == (role == .admin))
    }

    @Test func test_store_page_access_when_roles_are_off_then_the_page_is_allowed() {
        // Given
        let sut = POSExternalViewContext(session: UnrestrictedPOSAccessSession())

        // Then
        #expect(sut.canOpenAuthenticatedStorePage)
    }

    @Test func test_store_page_access_when_admin_pin_is_unset_then_the_page_is_allowed() {
        // Given
        let session = MockPOSAccessSession(isPINProtectionEnabled: false)
        let sut = POSExternalViewContext(session: session)

        // Then
        #expect(sut.canOpenAuthenticatedStorePage)
    }

    @Test func test_store_page_access_when_admin_locks_and_cashier_unlocks_then_stays_restricted() async throws {
        // Given
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.admin.staff,
                                           signInResult: .success(POSLocalRole.cashier.staff))
        let sut = POSExternalViewContext(session: session)
        #expect(sut.canOpenAuthenticatedStorePage)

        // When
        session.lock()
        #expect(!sut.canOpenAuthenticatedStorePage)
        try await session.signIn(withPIN: "2222")

        // Then
        #expect(!sut.canOpenAuthenticatedStorePage)
    }

    @Test func test_store_page_access_when_admin_approves_a_cashier_action_then_stays_restricted() async throws {
        // Given
        let session = MockPOSAccessSession(currentStaff: POSLocalRole.cashier.staff)
        let sut = POSExternalViewContext(session: session)

        // When
        try await session.requestManagerApproval(withPIN: "1111", for: .manageStoreSettings)

        // Then
        #expect(!sut.canOpenAuthenticatedStorePage)
    }
}
