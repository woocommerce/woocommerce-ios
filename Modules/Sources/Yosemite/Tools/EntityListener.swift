import Foundation
import CoreData
import Storage


/// EntityListener: Observes changes performed over a specified ReadOnly Entity, and executes the callback Closures, as required.
/// *Note:* The type T is expected to be a ReadOnly one.
///
@MainActor
public final class EntityListener<T: ReadOnlyType>: NSObject {

    /// NSManagedObjectContext associated to the Main Thread.
    ///
    private let viewContext: NSManagedObjectContext

    /// Last known state of the Observed ReadOnly Entity.
    ///
    public private(set) var readOnlyEntity: T

    /// Closure to be executed whenever the associated Storage.Entity is: (Updated | Refreshed | Inserted).
    ///
    public var onUpsert: ((T) -> Void)?

    /// Closure to be executed whenever the associated Storage.Entity is deleted and re-inserted within
    /// a single change notification — i.e. replaced wholesale, such as when the orders list deletes all
    /// stored orders and re-saves the fetched page in one save. Receives the replacement entity.
    /// `onUpsert` is also executed in this scenario, with the same replacement entity.
    /// A deletion without a replacement executes no closure.
    ///
    public var onReplace: ((T) -> Void)?

    /// Designated Initializer.
    ///
    public init(viewContext: NSManagedObjectContext, readOnlyEntity: T) {
        /// This tool expects a *ReadOnly* entity. We'll make sure we haven't received a NSMO.
        ///
        assert(readOnlyEntity is NSManagedObject == false)

        self.viewContext = viewContext
        self.readOnlyEntity = readOnlyEntity
        super.init()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(viewContextDidChange),
                                               name: .NSManagedObjectContextObjectsDidChange,
                                               object: viewContext)
    }

    /// Handles the ContextObjectDidChange Notification triggered by the ViewContext.
    ///
    @objc private func viewContextDidChange(notification: Notification) {
        guard let note = ManagedObjectsDidChangeNotification(notification: notification) else {
            return
        }

        /// Scenario: Upsert (Insert + Update + Refresh)
        ///
        let upsertedEntity: T? = {
            guard let storageEntity = readOnlyConvertible(from: note.upsertedObjects, representing: readOnlyEntity),
                  let updatedEntity = storageEntity.toTypeErasedReadOnly() as? T else {
                return nil
            }
            return updatedEntity
        }()
        if let upsertedEntity {
            readOnlyEntity = upsertedEntity
            onUpsert?(readOnlyEntity)
        }

        /// Scenario: Replaced — deleted while the same change set also re-inserts the entity.
        ///
        if readOnlyConvertible(from: note.deletedObjects, representing: readOnlyEntity) != nil,
           let upsertedEntity {
            onReplace?(upsertedEntity)
        }
    }

    /// Convenience Initializer.
    ///
    public convenience init(storageManager: CoreDataManager, readOnlyEntity: T) {
        self.init(viewContext: storageManager.persistentContainer.viewContext,
                  readOnlyEntity: readOnlyEntity)
    }
}


// MARK: - Private Methods
//
private extension EntityListener {

    /// Returns the first NSManagedObject stored in a given collection, which represents the specified (ReadOnly) entity.
    ///
    func readOnlyConvertible(from storageEntities: Set<NSManagedObject>, representing readOnlyEntity: T) -> TypeErasedReadOnlyConvertible? {
        for case let storageEntity as TypeErasedReadOnlyConvertible in storageEntities {
            guard readOnlyEntity.isReadOnlyRepresentation(of: storageEntity) else {
                continue
            }

            return storageEntity
        }

        return nil
    }
}
