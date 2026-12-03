enum POSPINSetupReminderPresentation: Equatable {
    case idle
    case presented
    case dismissed

    var isPresented: Bool {
        get { self == .presented }
        set { self = newValue ? .presented : .dismissed }
    }

    mutating func apply(_ action: PointOfSaleDashboardViewHelper.PINSetupReminderAction) -> PointOfSaleDashboardViewHelper.PINSetupReminderAction {
        guard self == .idle else { return .none }
        switch action {
        case .none: break
        case .show: self = .presented
        case .acknowledge: self = .idle
        }
        return action
    }
}
