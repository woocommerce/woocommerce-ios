import Testing
@testable import PointOfSale

@MainActor
struct POSExternalViewContextTests {
    @Test(arguments: POSLocalRole.allCases)
    func test_web_sign_in_when_protected_then_only_store_settings_capability_allows_app_session(role: POSLocalRole) {
        // Given
        let session = MockPOSAccessSession(currentStaff: role.staff)
        let sut = POSExternalViewContext(session: session)

        // Then
        #expect(sut.canReuseAppWebSignIn == (role == .admin))
    }

    @Test func test_web_sign_in_when_unprotected_then_app_session_is_allowed() {
        // Given
        let sut = POSExternalViewContext(session: UnrestrictedPOSAccessSession())

        // Then
        #expect(sut.canReuseAppWebSignIn)
    }
}
