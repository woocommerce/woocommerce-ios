import Foundation
import Observation

/// The host supplies current sections and forwards actions to the existing Order Details routing.
@MainActor
@Observable
final class StoreOrderDetailsRendererStore {
    struct Actions {
        var onRowSelected: (IndexPath) -> Void = { _ in }
        var onCellAction: (OrderDetailsDataSource.CellActionType, IndexPath?) -> Void = { _, _ in }
        var onCopy: (IndexPath) -> Void = { _ in }
        var menuActions: (OrderDetailsDataSource.Menu) -> [OrderDetailsDataSource.MenuAction] = { _ in [] }
        var onRefresh: () async -> Void = {}
    }

    private(set) var sections: [StoreOrderDetailsSection]
    var isLoadingReceipt = false

    let actions: Actions

    init(sections: [StoreOrderDetailsSection] = [], actions: Actions = Actions()) {
        self.sections = sections
        self.actions = actions
    }

    func update(sections: [StoreOrderDetailsSection]) {
        self.sections = sections
    }
}
