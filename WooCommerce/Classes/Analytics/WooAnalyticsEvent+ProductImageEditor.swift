import Foundation
import protocol WooFoundation.WooAnalyticsEventPropertyType

extension WooAnalyticsEvent {
    enum ProductImageEditor {
        /// The part of the editor that failed, as the error context is the same for all of them.
        enum ErrorStep: String {
            case imageLoad = "image_load"
            case backgroundRemoval = "background_removal"
            case editRender = "edit_render"
            case backgroundPhoto = "background_photo"
        }

        private enum Keys {
            static let errorContext = "error_context"
            static let errorType = "error_type"
            static let errorDescription = "error_description"
            static let errorStep = "error_step"
            static let duration = "duration"
            static let tool = "tool"
            static let saveMode = "save_mode"
            static let resultShown = "result_shown"
            static let enhanceOn = "enhance_on"
            static let enhanceAmount = "enhance_amount"
            static let shadowOn = "shadow_on"
            static let shadowAmount = "shadow_amount"
            static let exposure = "exposure"
            static let contrast = "contrast"
            static let saturation = "saturation"
            static let background = "background"
        }

        /// - Parameter duration: seconds from opening the editor until the image without its background is shown.
        static func completed(duration: TimeInterval) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .productImageRemoveBackgroundCompleted,
                              properties: [Keys.duration: rounded(duration)])
        }

        static func toolSelected(_ tool: ProductImageEditorTool) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .productImageEditorToolSelected,
                              properties: [Keys.tool: tool.analyticsValue])
        }

        static func saveButtonTapped(edits: ProductImageEdits, replacesExistingImage: Bool) -> WooAnalyticsEvent {
            var properties = properties(of: edits)
            properties[Keys.saveMode] = replacesExistingImage ? "replace" : "copy"
            return WooAnalyticsEvent(statName: .productImageRemoveBackgroundSaveButtonTapped, properties: properties)
        }

        /// - Parameter resultShown: whether the image without its background was shown before the editor was left.
        static func discarded(edits: ProductImageEdits, resultShown: Bool) -> WooAnalyticsEvent {
            var properties = properties(of: edits)
            properties[Keys.resultShown] = resultShown
            return WooAnalyticsEvent(statName: .productImageRemoveBackgroundDiscarded, properties: properties)
        }

        // The property keys match the Android event, so the generic `track(_:withError:)` keys are not used here.
        static func error(_ error: Error, context: String, step: ErrorStep) -> WooAnalyticsEvent {
            WooAnalyticsEvent(statName: .productImageRemoveBackgroundError,
                              properties: [
                                Keys.errorContext: context,
                                Keys.errorType: String(describing: type(of: error)),
                                Keys.errorDescription: String(describing: error),
                                Keys.errorStep: step.rawValue
                              ])
        }

        /// The edits the editor is left with, which tell the tools that were kept from the ones that were only tried.
        private static func properties(of edits: ProductImageEdits) -> [String: WooAnalyticsEventPropertyType] {
            [
                Keys.enhanceOn: edits.enhanceAmount != 0,
                Keys.enhanceAmount: rounded(edits.enhanceAmount),
                Keys.shadowOn: edits.shadowOpacity != 0,
                Keys.shadowAmount: rounded(edits.shadowOpacity),
                Keys.exposure: rounded(edits.exposure),
                Keys.contrast: rounded(edits.contrast),
                Keys.saturation: rounded(edits.saturation),
                Keys.background: edits.background.analyticsValue
            ]
        }

        /// Two decimals keep the values of a slider groupable.
        private static func rounded(_ value: Double) -> Double {
            (value * 100).rounded() / 100
        }
    }
}

// The values are spelled out so that renaming a case does not change what is tracked.

private extension ProductImageEditorTool {
    var analyticsValue: String {
        switch self {
        case .background:
            "background"
        case .enhance:
            "enhance"
        case .exposure:
            "exposure"
        case .contrast:
            "contrast"
        case .saturation:
            "saturation"
        case .shadow:
            "shadow"
        }
    }
}

private extension ProductImageBackground {
    var analyticsValue: String {
        switch self {
        case .color(let color):
            color.analyticsValue
        case .pattern(let pattern):
            pattern.analyticsValue
        case .photo:
            "photo"
        }
    }
}

private extension ProductImageBackgroundColor {
    var analyticsValue: String {
        switch self {
        case .white:
            "white"
        case .lightGray:
            "light_gray"
        case .cream:
            "cream"
        case .blush:
            "blush"
        case .sky:
            "sky"
        case .sage:
            "sage"
        case .charcoal:
            "charcoal"
        }
    }
}

private extension ProductImageBackgroundPattern {
    var analyticsValue: String {
        switch self {
        case .spotlight:
            "spotlight"
        case .sunrise:
            "sunrise"
        case .stripes:
            "stripes"
        case .checkerboard:
            "checkerboard"
        case .dots:
            "dots"
        }
    }
}
