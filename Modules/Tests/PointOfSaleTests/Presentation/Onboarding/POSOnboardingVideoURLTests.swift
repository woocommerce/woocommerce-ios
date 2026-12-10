import Testing
@testable import PointOfSale

struct POSOnboardingVideoURLTests {
    @Test func pointOfSaleOnboardingVideo_when_phone_then_returns_iPhone_video() {
        // When
        let url = POSConstants.URLs.pointOfSaleOnboardingVideo(isPhone: true)

        // Then
        #expect(url.asURL().absoluteString.contains("tYq9IuBMK8E"))
    }

    @Test func pointOfSaleOnboardingVideo_when_tablet_then_returns_iPad_video() {
        // When
        let url = POSConstants.URLs.pointOfSaleOnboardingVideo(isPhone: false)

        // Then
        #expect(url.asURL().absoluteString.contains("usA5iO-7dz4"))
    }
}
