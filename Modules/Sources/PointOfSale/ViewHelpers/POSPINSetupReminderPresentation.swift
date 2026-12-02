enum POSPINSetupReminderPresentation: Equatable {
    case idle
    case deferred
    case presented
    case dismissed

    var isPresented: Bool {
        get { self == .presented }
        set { self = newValue ? .presented : .dismissed }
    }

    func shouldRetry(isCoverPresented: Bool, isModalPresented: Bool) -> Bool {
        self == .deferred && !isCoverPresented && !isModalPresented
    }

    mutating func apply(_ action: PointOfSaleDashboardViewHelper.PINSetupReminderAction) -> PointOfSaleDashboardViewHelper.PINSetupReminderAction {
        guard self == .idle || self == .deferred else { return .none }
        switch action {
        case .none: break
        case .deferred: self = .deferred
        case .show: self = .presented
        case .acknowledge: self = .idle
        }
        return action
    }
}
