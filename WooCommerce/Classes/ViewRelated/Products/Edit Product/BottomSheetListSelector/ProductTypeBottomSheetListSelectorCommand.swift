import UIKit
import Yosemite
import WooFoundation

/// `BottomSheetListSelectorCommand` for selecting a product type for the selected Product.
///
final class ProductTypeBottomSheetListSelectorCommand: BottomSheetListSelectorCommand {
    typealias Model = BottomSheetProductType
    typealias Cell = ImageAndTitleAndTextTableViewCell

    enum Source {
        case creationForm
        case editForm(selected: BottomSheetProductType)
    }

    var data: [BottomSheetProductType] {
        switch source {
        case .creationForm:
            return selectableTypes
        case .editForm(let selected):
            return selectableTypes.filter { $0 != selected }
        }
    }

    let selected: BottomSheetProductType?

    private let source: Source
    private let onSelection: (BottomSheetProductType) -> Void
    private let selectableTypes: [BottomSheetProductType]
    private let backgroundColor: UIColor

    init(source: Source,
         subscriptionProductsEligibilityChecker: WooSubscriptionProductsEligibilityCheckerProtocol,
         backgroundColor: UIColor = .listForeground(modal: false),
         onSelection: @escaping (BottomSheetProductType) -> Void) {
        self.source = source
        self.onSelection = onSelection
        self.selectableTypes = BottomSheetProductType.selectableTypes(subscriptionProductsEligibilityChecker: subscriptionProductsEligibilityChecker)
        self.backgroundColor = backgroundColor
        if case let .editForm(selected) = source {
            self.selected = selected
        } else {
            self.selected = nil
        }
    }

    func configureCell(cell: ImageAndTitleAndTextTableViewCell, model: BottomSheetProductType) {
        let viewModel = ImageAndTitleAndTextTableViewCell.ViewModel(title: model.actionSheetTitle,
                                                                    text: model.actionSheetDescription,
                                                                    image: model.actionSheetImage.withRenderingMode(.alwaysTemplate),
                                                                    imageTintColor: .systemColor(.secondaryLabel),
                                                                    numberOfLinesForTitle: 0,
                                                                    numberOfLinesForText: 0)
        let accessibilityIdentifier = "product-type-option-\(model.id)"
        // BottomSheetListSelectorCommand is nonisolated; UIKit calls this helper on the main actor.
        MainActor.assumeIsolated {
            cell.accessibilityIdentifier = accessibilityIdentifier
        }
        cell.updateUI(viewModel: viewModel)
        cell.updateBackgroundColor(backgroundColor)
    }

    func handleSelectedChange(selected: BottomSheetProductType) {
        onSelection(selected)
    }

    func isSelected(model: BottomSheetProductType) -> Bool {
        return model == selected
    }
}
