import CoreGraphics

/// Design ref: 1qcjzXitBHU7xPnpCOWnNM-fi-1114_19201
enum POSErrorAndAlertIconSize: Equatable {
    enum Inline {
        case small
        case medium
    }

    case fullScreen
    case dialog
    case inline(Inline)

    func dimension(in metrics: POSMetrics) -> CGFloat {
        switch self {
        case .fullScreen:
            return metrics.statusIconSize.fullScreen
        case .dialog:
            return metrics.statusIconSize.dialog
        case .inline(.small):
            return 40
        case .inline(.medium):
            return 56
        }
    }
}
