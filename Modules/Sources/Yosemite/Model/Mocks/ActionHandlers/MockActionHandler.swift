import Foundation
import Storage
import CoreData

protocol MockActionHandler {
    associatedtype ActionType

    var storageManager: StorageManagerType { get }
    var objectGraph: MockObjectGraph { get }
    func handle(action: ActionType)
}

extension MockActionHandler {

    /// A helper method to keep ActionHandler switch statements clean
    func unimplementedAction<T>(action: T) where T: Action {
        let message = "⚠️ [MockActionHandler] Unhandled action: \(action.identifier) \(String(describing: action))"
        DDLogWarn(message)
        assertionFailure(message)
    }

    /// A helper that immediately returns a success for `Result<Void>` closure patterns
    func success(_ onCompletion: (Result<(), Error>) -> Void) {
        onCompletion(.success(()))
    }

    /// A helper that immediately returns a success for `Error?` closure patterns
    func success(_ onCompletion: (Error?) -> ()) {
        onCompletion(nil)
    }

    /// A helper that immediately returns an empty array for any callback that takes an array
    func success<T>(_ onCompletion: ([T], (Error?)) -> ()) {
        onCompletion([], nil)
    }

    /// A no-op helper for write operations in MockActionHandler subclasses
    func success() {}

    /// A helper for saving mock objects into Core Data
    func save<U: ReadOnlyConvertible & NSManagedObject>(mocks: [U.ReadOnlyType],
                                                       as dataType: U.Type,
                                                       onCompletion: @escaping (Error?) -> Void) where U.ReadOnlyType: Sendable {
        // The screenshot actions supply main-thread callbacks. Only the .main completion
        // invokes them. Remove the alias once all action completions are Sendable.
        nonisolated(unsafe) let complete = onCompletion
        storageManager.performAndSave({ storage in
            let objects: [NSManagedObject] = mocks.map {
                let newObject = storage.insertNewObject(ofType: U.self)
                newObject.update(with: $0)
                return newObject
            }

            // Obtain permanent IDs inside the same block
            try storage.obtainPermanentIDs(for: objects)
        }, completion: { result in
            switch result {
            case .success:
                complete(nil)
            case .failure(let error):
                complete(error)
            }
        }, on: .main)
    }
}
