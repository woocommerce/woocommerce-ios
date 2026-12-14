import Foundation

extension WooAnalyticsEvent {
    enum ProductImageEditor {
        private enum Keys {
            static let errorContext = "error_context"
            static let errorType = "error_type"
            static let errorDescription = "error_description"
        }

        // The property keys match the Android event, so the generic `track(_:withError:)` keys are not used here.
        static func error(_ error: Error, context: String) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .productImageRemoveBackgroundError,
                              properties: [
                                Keys.errorContext: context,
                                Keys.errorType: String(describing: type(of: error)),
                                Keys.errorDescription: String(describing: error)
                              ])
        }
    }
}
