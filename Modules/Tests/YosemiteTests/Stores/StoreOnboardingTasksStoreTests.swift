import XCTest
import TestKit
import YosemiteTestHelpers
@testable import Networking
@testable import Yosemite

@MainActor
final class StoreOnboardingTasksStoreTests: XCTestCase {
    /// Mock Dispatcher.
    private var dispatcher: Dispatcher!

    /// Mock Storage: InMemory.
    private var storageManager: MockStorageManager!

    /// Mock Network: Allows us to inject predefined responses.
    private var network: MockNetwork!

    private var remote: MockStoreOnboardingTasksRemote!
    private var store: StoreOnboardingTasksStore!

    override func setUp() async throws {
        try await super.setUp()
        dispatcher = Dispatcher()
        storageManager = MockStorageManager()
        network = MockNetwork()
        remote = MockStoreOnboardingTasksRemote()
        store = StoreOnboardingTasksStore(dispatcher: dispatcher,
                                          storageManager: storageManager,
                                          network: network,
                                          remote: remote)
    }

    override func tearDown() async throws {
        store = nil
        remote = nil
        network = nil
        storageManager = nil
        dispatcher = nil
        try await super.tearDown()
    }


    // MARK: - `loadOnboardingTasks`

    func test_loadOnboardingTasks_returns_tasks_on_success() async throws {
        // Given
        remote.whenLoadingOnboardingTasks(thenReturn: .success([.init(isComplete: true, type: .launchStore)]))

        // When
        let result: Result<[StoreOnboardingTask], Error> = try await waitForCompletion { promise in
            let action = StoreOnboardingTasksAction.loadOnboardingTasks(siteID: 0) { result in
                promise(result)
            }
            self.store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let tasks = try XCTUnwrap(result.get())
        XCTAssertEqual(tasks, [.init(isComplete: true, type: .launchStore)])
    }

    func test_loadOnboardingTasks_returns_sorted_tasks_with_wcpay_before_launchStore_on_success() async throws {
        // Given
        let unsortedTasks: [StoreOnboardingTask] = [.init(isComplete: true, type: .unsupported("")),
                                                    .init(isComplete: true, type: .launchStore),
                                                    .init(isComplete: true, type: .addFirstProduct),
                                                    .init(isComplete: true, type: .storeDetails),
                                                    .init(isComplete: true, type: .woocommercePayments)]
        remote.whenLoadingOnboardingTasks(thenReturn: .success(unsortedTasks))

        // When
        let result: Result<[StoreOnboardingTask], Error> = try await waitForCompletion { promise in
            let action = StoreOnboardingTasksAction.loadOnboardingTasks(siteID: 0) { result in
                promise(result)
            }
            self.store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let tasks = try XCTUnwrap(result.get())
        XCTAssertEqual(tasks, [.init(isComplete: true, type: .addFirstProduct),
                               .init(isComplete: true, type: .storeDetails),
                               .init(isComplete: true, type: .woocommercePayments),
                               .init(isComplete: true, type: .launchStore),
                               .init(isComplete: true, type: .unsupported(""))])
    }

    func test_loadOnboardingTasks_returns_sorted_tasks_with_payments_after_launchStore_on_success() async throws {
        // Given
        let unsortedTasks: [StoreOnboardingTask] = [.init(isComplete: true, type: .unsupported("")),
                                                    .init(isComplete: true, type: .launchStore),
                                                    .init(isComplete: true, type: .addFirstProduct),
                                                    .init(isComplete: true, type: .storeDetails),
                                                    .init(isComplete: true, type: .payments)]
        remote.whenLoadingOnboardingTasks(thenReturn: .success(unsortedTasks))

        // When
        let result: Result<[StoreOnboardingTask], Error> = try await waitForCompletion { promise in
            let action = StoreOnboardingTasksAction.loadOnboardingTasks(siteID: 0) { result in
                promise(result)
            }
            self.store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let tasks = try XCTUnwrap(result.get())
        XCTAssertEqual(tasks, [.init(isComplete: true, type: .addFirstProduct),
                               .init(isComplete: true, type: .storeDetails),
                               .init(isComplete: true, type: .launchStore),
                               .init(isComplete: true, type: .payments),
                               .init(isComplete: true, type: .unsupported(""))])
    }

    func test_loadOnboardingTasks_returns_error_on_failure() async throws {
        // Given
        remote.whenLoadingOnboardingTasks(thenReturn: .failure(NetworkError.timeout()))

        // When
        let result: Result<[StoreOnboardingTask], Error> = try await waitForCompletion { promise in
            let action = StoreOnboardingTasksAction.loadOnboardingTasks(siteID: 0) { result in
                promise(result)
            }
            self.store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
        let error = try XCTUnwrap(result.failure)
        XCTAssertEqual(error as? NetworkError, .timeout())
    }
}
