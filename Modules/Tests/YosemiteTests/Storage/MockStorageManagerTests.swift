import CoreData
import Testing
import Yosemite
import YosemiteTestHelpers

@MainActor
struct MockStorageManagerTests {
    @Test func test_viewStorage_when_managers_coexist_then_records_and_object_IDs_are_isolated() throws {
        // Given
        let first = MockStorageManager()
        let second = MockStorageManager()
        let firstURI = try insertAccount(in: first)

        // When
        let otherCoordinator = second.persistentContainer.persistentStoreCoordinator

        // Then
        #expect(second.viewStorage.countObjects(ofType: StorageAccount.self) == 0)
        #expect(otherCoordinator.managedObjectID(forURIRepresentation: firstURI) == nil)
        #expect(try insertAccount(in: second) != firstURI)
        #expect(first.viewStorage.countObjects(ofType: StorageAccount.self) == 1)
    }

    @Test func test_reset_when_store_has_data_then_discards_records_and_invalidates_object_IDs() throws {
        // Given
        let manager = MockStorageManager()
        let uri = try insertAccount(in: manager)

        // When
        manager.reset(onCompletion: nil)

        // Then
        #expect(manager.viewStorage.countObjects(ofType: StorageAccount.self) == 0)
        #expect(manager.persistentContainer.persistentStoreCoordinator.managedObjectID(forURIRepresentation: uri) == nil)
        #expect(try insertAccount(in: manager) != uri)
    }

    private func insertAccount(in manager: MockStorageManager) throws -> URL {
        manager.performAndSave({ storage in
            let account = storage.insertNewObject(ofType: StorageAccount.self)
            account.userID = 1
            account.username = "test"
        }, completion: {}, on: .main)
        let account = try #require(manager.viewStorage.firstObject(ofType: StorageAccount.self))
        try #require(!account.objectID.isTemporaryID)
        return account.objectID.uriRepresentation()
    }
}
