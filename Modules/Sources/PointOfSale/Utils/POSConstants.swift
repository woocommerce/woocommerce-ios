import Foundation

enum POSConstants {
    enum URLs: String, CaseIterable {
        /// Returns the URL version of the receiver
        ///
        func asURL() -> URL {
            Self.trustedURL(self.rawValue)
        }

        /// URL for Point of Sale documentation
        ///
        case pointOfSaleDocumentation = "https://woocommerce.com/document/woo-mobile-app-point-of-sale-mode/"

        case pointOfSaleSecurityDocumentation = "https://woocommerce.com/document/woocommerce-pos-security-pins/"

        /// URL for Point of Sale's barcode scanner documentation
        ///
        case pointOfSaleBarcodeScannerDocumentation = "https://woocommerce.com/document/point-of-sale-mode-barcode-scanning/"

        /// URL for Point of Sale's IPP Woo Payments documentation
        ///
        case inPersonPaymentsLearnMoreWCPay =
                "https://woocommerce.com/document/getting-started-with-in-person-payments-woopayments/"

        /// Privacy-enhanced embeds of the video of a POS sale on iPhone and on iPad, played from the first step of the onboarding guide.
        /// They don't autoplay because closing the video loads them again to stop it.
        ///
        case pointOfSaleOnboardingVideoPhone = "https://www.youtube-nocookie.com/embed/tYq9IuBMK8E?playsinline=1&rel=0"
        case pointOfSaleOnboardingVideoTablet = "https://www.youtube-nocookie.com/embed/usA5iO-7dz4?playsinline=1&rel=0"

        static func pointOfSaleOnboardingVideo(isPhone: Bool) -> URLs {
            isPhone ? .pointOfSaleOnboardingVideoPhone : .pointOfSaleOnboardingVideoTablet
        }
    }
}

private extension POSConstants.URLs {
    /// Convert a `string` to a `URL`. Crash if it is malformed.
    ///
    private static func trustedURL(_ url: String) -> URL {

        if let url = URL(string: url) {
            return url
        } else if let escapedString = url.addingPercentEncoding(withAllowedCharacters: NSCharacterSet.urlQueryAllowed),
                  let escapedURL = URL(string: escapedString) {
            return escapedURL
        } else {
            fatalError("Expected URL \(url) to be a well-formed URL.")
        }
    }
}
