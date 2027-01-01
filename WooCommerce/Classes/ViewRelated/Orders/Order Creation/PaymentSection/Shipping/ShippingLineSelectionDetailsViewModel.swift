import SwiftUI
import WooFoundation
import Yosemite
import protocol Storage.StorageManagerType
import Combine

class ShippingLineSelectionDetailsViewModel: ObservableObject, Identifiable {
    private var siteID: Int64
    private let storageManager: StorageManagerType
    private let analytics: Analytics
    private let currencyFormatter: CurrencyFormatter

    /// Closure to be invoked when the shipping line is added or updated.
    ///
    var didSelectSave: ((ShippingLine) -> Void)

    /// Closure to be invoked when the shipping line is removed.
    ///
    var didSelectRemove: ((ShippingLine) -> Void)

    /// View model for the amount text field with currency symbol.
    ///
    let formattableAmountViewModel: FormattableAmountTextFieldViewModel

    /// Stores the method selected by the merchant.
    ///
    @Published var selectedMethod: ShippingMethod

    /// Text color for the selected method.
    ///
    var selectedMethodColor: Color {
        Color(selectedMethod.methodID.isEmpty ? .placeholderText : .text)
    }

    /// Stores the method title entered by the merchant.
    ///
    @Published var methodTitle: String

    /// Instance ID of the selected zone method. `"0"` unlinks a line that had an instance.
    ///
    @Published private(set) var selectedInstanceID: String?

    /// Method title entered by user or placeholder if it's empty.
    ///
    private var finalMethodTitle: String {
        methodTitle.isNotEmpty ? methodTitle : Localization.namePlaceholder
    }

    private let shippingID: Int64
    private let initialMethodID: String
    private let initialAmount: Decimal?
    private let initialMethodTitle: String
    private let initialInstanceID: String?

    /// Whether the picker lists shipping zone methods.
    ///
    let showsZoneMethods: Bool

    /// Returns true when existing shipping line is edited.
    ///
    let isExistingShippingLine: Bool

    /// Shipping Method Results Controller.
    ///
    private lazy var shippingMethodResultsController: ResultsController<StorageShippingMethod> = {
        let predicate = NSPredicate(format: "siteID == %lld", siteID)
        let descriptor = NSSortDescriptor(key: "methodID", ascending: true)
        let resultsController = ResultsController<StorageShippingMethod>(storageManager: storageManager, matching: predicate, sortedBy: [descriptor])
        return resultsController
    }()

    private lazy var shippingZoneResultsController: ResultsController<StorageShippingZone> = {
        let predicate = NSPredicate(format: "siteID == %lld", siteID)
        // Zones keep `order` 0 until the merchant reorders them, so ties fall back to zone ID like wp-admin.
        let descriptors = [NSSortDescriptor(key: "order", ascending: true), NSSortDescriptor(key: "zoneID", ascending: true)]
        return ResultsController<StorageShippingZone>(storageManager: storageManager, matching: predicate, sortedBy: descriptors)
    }()

    /// Placeholder shipping method, when no store shipping method is selected.
    ///
    private let placeholderMethod: ShippingMethod

    /// Available shipping methods on the store.
    ///
    var shippingMethods: [ShippingMethod] = []

    /// Shipping zones with their methods, listed above `shippingMethods`.
    ///
    @Published private(set) var zoneSections: [ZoneSection] = []

    /// Set once the merchant picks a method, so late zone updates keep their choice.
    ///
    private var hasSelectedMethod = false

    /// Zone method currently selected, used to clear the values it filled in when switching to a method type.
    ///
    private var selectedZoneOption: ZoneMethodOption?

    /// Key of the selected row in the method picker.
    ///
    var selectedMethodKey: MethodKey {
        let key = MethodKey(methodID: selectedMethod.methodID, instanceID: selectedInstanceID)
        let isZoneMethod = zoneSections.contains { $0.options.contains { $0.key == key } }
        return isZoneMethod ? key : MethodKey(methodID: selectedMethod.methodID, instanceID: nil)
    }

    /// Returns true when there are valid pending changes.
    ///
    @Published var enableDoneButton: Bool = false

    init(siteID: Int64,
         shippingID: Int64?,
         initialMethodID: String,
         initialMethodTitle: String,
         initialInstanceID: String? = nil,
         shippingTotal: String,
         showsZoneMethods: Bool = false,
         locale: Locale = Locale.autoupdatingCurrent,
         storeCurrencySettings: CurrencySettings = ServiceLocator.currencySettings,
         storageManager: StorageManagerType = ServiceLocator.storageManager,
         analytics: Analytics = ServiceLocator.analytics,
         didSelectSave: @escaping ((ShippingLine) -> Void),
         didSelectRemove: @escaping ((ShippingLine) -> Void)) {
        self.siteID = siteID
        self.shippingID = shippingID ?? 0
        self.storageManager = storageManager
        self.analytics = analytics
        self.isExistingShippingLine = shippingID != nil
        self.initialMethodID = initialMethodID
        self.initialMethodTitle = initialMethodTitle
        // Ignored when zone methods are off, so saved lines stay as before.
        let instanceID = showsZoneMethods ? initialInstanceID : nil
        self.initialInstanceID = instanceID
        self.selectedInstanceID = instanceID
        self.showsZoneMethods = showsZoneMethods
        self.methodTitle = initialMethodTitle
        placeholderMethod = ShippingMethod(siteID: siteID, methodID: "", title: Localization.placeholderMethodTitle)
        selectedMethod = placeholderMethod

        let currencyFormatter = CurrencyFormatter(currencySettings: storeCurrencySettings)
        self.currencyFormatter = currencyFormatter
        if isExistingShippingLine, let initialAmount = currencyFormatter.convertToDecimal(shippingTotal) {
            self.initialAmount = initialAmount as Decimal
        } else {
            self.initialAmount = nil
        }

        self.formattableAmountViewModel = FormattableAmountTextFieldViewModel(size: .title2,
                                                                              locale: locale,
                                                                              storeCurrencySettings: storeCurrencySettings,
                                                                              allowNegativeNumber: true)
        if isExistingShippingLine, let initialAmount = self.initialAmount {
            formattableAmountViewModel.presetAmount(initialAmount)
        }

        self.didSelectSave = didSelectSave
        self.didSelectRemove = didSelectRemove

        configureShippingMethods()
        observeShippingLineDetailsForUIStates(with: currencyFormatter)
    }

    convenience init(siteID: Int64,
                     shippingLine: ShippingLine?,
                     showsZoneMethods: Bool = false,
                     locale: Locale = Locale.autoupdatingCurrent,
                     storeCurrencySettings: CurrencySettings = ServiceLocator.currencySettings,
                     storageManager: StorageManagerType = ServiceLocator.storageManager,
                     analytics: Analytics = ServiceLocator.analytics,
                     didSelectSave: @escaping ((ShippingLine) -> Void),
                     didSelectRemove: @escaping ((ShippingLine) -> Void)) {
        self.init(siteID: siteID,
                  shippingID: shippingLine?.shippingID,
                  initialMethodID: shippingLine?.methodID ?? "",
                  initialMethodTitle: shippingLine?.methodTitle ?? "",
                  initialInstanceID: shippingLine?.instanceID,
                  shippingTotal: shippingLine?.total ?? "",
                  showsZoneMethods: showsZoneMethods,
                  locale: locale,
                  storeCurrencySettings: storeCurrencySettings,
                  storageManager: storageManager,
                  analytics: analytics,
                  didSelectSave: didSelectSave,
                  didSelectRemove: didSelectRemove)
    }

    /// Saves the shipping line. An empty amount is saved as 0, the amount its placeholder shows.
    ///
    func saveData() {
        let amount = formattableAmountViewModel.amount.isEmpty ? "0" : formattableAmountViewModel.normalizedAmount
        let shippingLine = ShippingLine(shippingID: shippingID,
                                        methodTitle: finalMethodTitle,
                                        methodID: selectedMethod.methodID,
                                        instanceID: selectedInstanceID,
                                        total: amount,
                                        totalTax: "",
                                        taxes: [])
        didSelectSave(shippingLine)
    }

    func removeShippingLine() {
        let shippingLine = ShippingLine(shippingID: shippingID,
                                        methodTitle: finalMethodTitle,
                                        methodID: selectedMethod.methodID,
                                        total: formattableAmountViewModel.amount,
                                        totalTax: "",
                                        taxes: [])
        didSelectRemove(shippingLine)
    }

    /// Selects a method type from the "Other methods" list.
    ///
    func selectMethod(_ method: ShippingMethod) {
        hasSelectedMethod = true
        clearValues(filledBy: selectedZoneOption)
        selectedZoneOption = nil
        selectedMethod = method
        selectedInstanceID = initialInstanceID == nil ? nil : "0"
        trackShippingMethodSelected(method)
    }

    /// Selects a zone method and fills the name and amount from it.
    /// When the cost is not a plain number, keeps an amount the merchant entered and clears one filled by the previous zone method.
    ///
    func selectZoneMethod(_ option: ZoneMethodOption) {
        hasSelectedMethod = true
        selectedMethod = ShippingMethod(siteID: siteID, methodID: option.methodID, title: option.title)
        selectedInstanceID = option.instanceID
        let previousOption = selectedZoneOption
        selectedZoneOption = option
        methodTitle = option.title
        if let amount = amount(for: option) {
            formattableAmountViewModel.presetAmount(amount)
        } else {
            clearAmount(filledBy: previousOption)
        }
        trackShippingMethodSelected(selectedMethod)
    }

    /// Tracks when a shipping method is selected
    ///
    func trackShippingMethodSelected(_ selectedMethod: ShippingMethod) {
        analytics.track(event: .Orders.orderShippingMethodSelected(methodID: selectedMethod.methodID))
    }
}

// MARK: Configuration

private extension ShippingLineSelectionDetailsViewModel {
    /// Observes changes to the shipping line method, amount, and method title to determine the state of the "Done" button.
    ///
    func observeShippingLineDetailsForUIStates(with currencyFormatter: CurrencyFormatter) {
        formattableAmountViewModel.$amount
            .combineLatest($methodTitle, $selectedMethod, $selectedInstanceID)
            .map { [weak self] amount, methodTitle, selectedMethod, selectedInstanceID in
                guard let self else {
                    return false
                }
                let amountUpdated: Bool
                if amount.isEmpty {
                    // An empty amount counts as 0, so on its own it is not a change to a new line.
                    amountUpdated = (self.initialAmount ?? 0) != 0
                } else if let amountDecimal = currencyFormatter.convertToDecimal(amount) as? Decimal {
                    amountUpdated = amountDecimal != self.initialAmount
                } else {
                    return false
                }
                let methodTitleUpdated = methodTitle != self.initialMethodTitle
                let methodUpdated = selectedMethod.methodID != self.initialMethodID || selectedInstanceID != self.initialInstanceID
                return amountUpdated || methodTitleUpdated || methodUpdated
        }.assign(to: &$enableDoneButton)
    }

    /// Configures the available and selected shipping methods for display.
    ///
    func configureShippingMethods() {
        updateShippingMethodResultsController()
        if showsZoneMethods {
            configureShippingZoneResultsController()
        }
        initializeSelectedMethod()
    }

    /// Fetches shipping methods from storage.
    ///
    func updateShippingMethodResultsController() {
        do {
            try shippingMethodResultsController.performFetch()
            // The app previously set the shipping method ID to "other" when shipping was added in the app.
            // This option is not included in the remote list of shipping methods so we add it here.
            let otherMethod = ShippingMethod(siteID: siteID, methodID: "other", title: "Other")
            shippingMethods = [placeholderMethod] + shippingMethodResultsController.fetchedObjects + [otherMethod]
        } catch {
            DDLogError("⛔️ Error fetching shipping methods from storage: \(error)")
        }
    }

    /// Fetches shipping zones from storage and keeps listening, as the zone sync can finish after the picker opens.
    ///
    func configureShippingZoneResultsController() {
        shippingZoneResultsController.onDidChangeContent = { [weak self] in
            self?.refreshZoneSections()
        }
        shippingZoneResultsController.onDidResetContent = { [weak self] in
            self?.refreshZoneSections()
        }
        do {
            try shippingZoneResultsController.performFetch()
            updateZoneSections()
        } catch {
            DDLogError("⛔️ Error fetching shipping zones from storage: \(error)")
        }
    }

    func refreshZoneSections() {
        updateZoneSections()
        guard !hasSelectedMethod else {
            return
        }
        initializeSelectedMethod()
    }

    /// The "Locations not covered" zone (ID 0) goes last, as in wp-admin.
    ///
    func updateZoneSections() {
        let zones = shippingZoneResultsController.fetchedObjects
        zoneSections = (zones.filter { $0.zoneID != 0 } + zones.filter { $0.zoneID == 0 })
            .map { ZoneSection(zone: $0) }
            .filter { $0.options.isNotEmpty }
    }

    /// Sets the initial selected method: the zone method with the line's instance, else the method type.
    ///
    func initializeSelectedMethod() {
        let initialKey = MethodKey(methodID: initialMethodID, instanceID: initialInstanceID)
        let option = zoneSections.flatMap(\.options).first(where: { $0.key == initialKey })
        selectedZoneOption = option
        if let option {
            selectedMethod = ShippingMethod(siteID: siteID, methodID: option.methodID, title: option.title)
        } else {
            selectedMethod = shippingMethods.first(where: { $0.methodID == initialMethodID }) ?? placeholderMethod
        }
    }

    /// Clears the name and amount that still hold the zone method's values. Values the merchant edited stay.
    ///
    func clearValues(filledBy option: ZoneMethodOption?) {
        guard let option else {
            return
        }
        if methodTitle == option.title {
            methodTitle = ""
        }
        clearAmount(filledBy: option)
    }

    /// Clears the amount if it still holds the zone method's cost.
    ///
    func clearAmount(filledBy option: ZoneMethodOption?) {
        if let option,
           let zoneAmount = amount(for: option),
           currencyFormatter.convertToDecimal(formattableAmountViewModel.amount) as Decimal? == zoneAmount {
            formattableAmountViewModel.clearAmountAndPlaceholder()
        }
    }

    /// Amount to preset for a zone method. `nil` when the cost is not a plain number, like `10 * [qty]`.
    ///
    func amount(for option: ZoneMethodOption) -> Decimal? {
        if option.methodID == Constants.freeShippingMethodID {
            return 0
        }
        guard let cost = option.cost?.trimmingCharacters(in: .whitespaces),
              cost.isNotEmpty,
              cost.allSatisfy({ Constants.plainCostCharacters.contains($0) }) else {
            return nil
        }
        return currencyFormatter.convertToDecimal(cost) as Decimal?
    }
}

// MARK: Zone methods

extension ShippingLineSelectionDetailsViewModel {
    /// Identifies a picker row. Method types have no instance ID.
    ///
    struct MethodKey: Hashable {
        let methodID: String
        let instanceID: String?
    }

    struct ZoneMethodOption: Hashable, Identifiable {
        let methodID: String
        let instanceID: String
        let title: String
        let cost: String?

        var id: String { instanceID }

        var key: MethodKey {
            MethodKey(methodID: methodID, instanceID: instanceID)
        }
    }

    struct ZoneSection: Hashable, Identifiable {
        let id: Int64
        let title: String
        let options: [ZoneMethodOption]
    }
}

private extension ShippingLineSelectionDetailsViewModel.ZoneSection {
    init(zone: ShippingZone) {
        self.init(id: zone.zoneID,
                  title: zone.name,
                  options: zone.methods.map {
            ShippingLineSelectionDetailsViewModel.ZoneMethodOption(methodID: $0.methodID,
                                                                   instanceID: String($0.instanceID),
                                                                   title: $0.title,
                                                                   cost: $0.cost)
        })
    }
}

// MARK: Constants

private extension ShippingLineSelectionDetailsViewModel {
    enum Constants {
        static let freeShippingMethodID = "free_shipping"
        static let plainCostCharacters = Set("0123456789.,")
    }
}

extension ShippingLineSelectionDetailsViewModel {
    enum Localization {
        static let namePlaceholder = NSLocalizedString("order.shippingLineDetails.namePlaceholder",
                                                       value: "Shipping",
                                                       comment: "Placeholder for the name field on the Shipping Line Details screen in order form")
        static let placeholderMethodTitle = NSLocalizedString("order.shippingLineDetails.placeholderMethodTitle",
                                                              value: "N/A",
                                                              comment: "Title for the placeholder shipping method on the Shipping Line Details screen")
    }
}
