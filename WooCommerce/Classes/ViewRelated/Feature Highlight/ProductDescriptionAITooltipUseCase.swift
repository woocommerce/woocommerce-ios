import Foundation

struct ProductDescriptionAITooltipUseCase {
    private let userDefaults: UserDefaults
    private let isDescriptionAIEnabled: Bool

    init(userDefaults: UserDefaults = UserDefaults.standard,
         isDescriptionAIEnabled: Bool) {
        self.userDefaults = userDefaults
        self.isDescriptionAIEnabled = isDescriptionAIEnabled
    }

    var hasDismissedWriteWithAITooltip: Bool {
        get {
            userDefaults.bool(forKey: UserDefaults.Key.hasDismissedWriteWithAITooltip.rawValue)
        }
        set {
            userDefaults.set(newValue, forKey: UserDefaults.Key.hasDismissedWriteWithAITooltip.rawValue)
        }
    }

    var numberOfTimesWriteWithAITooltipIsShown: Int {
        get {
            userDefaults.integer(forKey: UserDefaults.Key.numberOfTimesWriteWithAITooltipIsShown.rawValue)
        }
        set {
            userDefaults.set(newValue, forKey: UserDefaults.Key.numberOfTimesWriteWithAITooltipIsShown.rawValue)
        }
    }

    /// The impression limit applies when starting a new presentation.
    func shouldShowTooltip(for product: ProductFormDataModel, isAlreadyPresented: Bool = false) -> Bool {
        guard isDescriptionAIEnabled else {
            return false
        }

        guard product.description?.isEmpty == true else {
            return false
        }

        return !hasDismissedWriteWithAITooltip && (isAlreadyPresented || numberOfTimesWriteWithAITooltipIsShown < 3)
    }
}
