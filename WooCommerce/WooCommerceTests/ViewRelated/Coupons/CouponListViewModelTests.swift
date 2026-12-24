import Combine
import XCTest
import YosemiteTestHelpers
@testable import WooCommerce
import Yosemite

import protocol Storage.StorageManagerType
import protocol Storage.StorageType
import enum Storage.FeedbackType
import struct Storage.FeedbackSettings

@MainActor
final class CouponListViewModelTests: XCTestCase {
    private var mockStorageManager: MockStorageManager!
    private var mockStoresManager: MockStoresManager!
    private var mockSyncingCoordinator: MockSyncingCoordinator!
    private var sut: CouponListViewModel!
    private var searchRequests: [SearchRequest] = []
    private var receivedNotices: [Notice] = []
    private var cancellables = Set<AnyCancellable>()

    private var mockStorage: StorageType {
        mockStorageManager.viewStorage
    }

    override func setUp() async throws {
        try await super.setUp()
        createMocks()
        sut = CouponListViewModel(siteID: 123, storageManager: mockStorageManager)
    }

    private func createMocks() {
        mockStorageManager = MockStorageManager()
        mockStoresManager = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        mockSyncingCoordinator = MockSyncingCoordinator()
    }

    private func setUpWithCouponFetched(injectedStores: StoresManager? = nil) {
        let coupon = Coupon.fake().copy(siteID: 123, couponID: 1234, code: "coupon")
        mockStorageManager.insertSampleCoupon(readOnlyCoupon: coupon)
        if let stores = injectedStores {
            sut = CouponListViewModel(siteID: 123,
                                      storesManager: stores,
                                      storageManager: mockStorageManager)
        } else {
            sut = CouponListViewModel(siteID: 123,
                                      storageManager: mockStorageManager)
        }
        sut.buildCouponViewModels()
    }

    override func tearDown() async throws {
        cancellables.removeAll()
        searchRequests.forEach { $0.complete(.success([])) }
        searchRequests.removeAll()
        receivedNotices.removeAll()
        mockStorageManager = nil
        mockSyncingCoordinator = nil
        mockStoresManager = nil
        sut = nil
        try await super.tearDown()
    }

    // MARK: - Tests
    //
    func test_viewDidLoad_calls_synchronizeFirstPage_on_syncCoordinator() {
        // Given
        sut = CouponListViewModel(siteID: 123,
                                  syncingCoordinator: mockSyncingCoordinator)

        // When
        sut.viewDidLoad()

        // Then
        XCTAssertTrue(mockSyncingCoordinator.spyDidCallSynchronizeFirstPage)
    }

    func test_viewDidLoad_starts_loading_state() {
        // When
        sut.viewDidLoad()

        // Then
        XCTAssertEqual(sut.state, .loading)
    }

    func test_sync_sends_correct_synchronize_coupons_action_to_store() throws {
        // Given
        sut = CouponListViewModel(siteID: 123,
                                  storesManager: mockStoresManager)
        // When
        sut.sync(pageNumber: 4, pageSize: 8, reason: nil, onCompletion: nil)

        // Then
        let action = try XCTUnwrap(mockStoresManager.receivedActions.last as? CouponAction)
        switch action {
        case let .synchronizeCoupons(siteID, pageNumber, pageSize, _):
            XCTAssertEqual(siteID, 123)
            XCTAssertEqual(pageNumber, 4)
            XCTAssertEqual(pageSize, 8)
        default:
            break
        }
    }

    func test_sync_sets_state_to_loading_when_first_page_loaded_without_data_present() {
        // When
        sut.sync(pageNumber: 1, pageSize: 10, reason: nil, onCompletion: nil)

        // Then
        XCTAssertEqual(sut.state, .loading)
    }

    func test_handleCouponSyncResult_sets_state_to_coupons_when_coupons_present() throws {
        // Given
        setUpWithCouponFetched()

        // When
        sut.handleCouponSyncResult(result: .success(false), pageNumber: 1)

        // Then
        XCTAssertEqual(sut.state, .coupons)
        XCTAssertEqual(sut.couponViewModels.count, 1)
    }

    func test_handleCouponSyncResult_shows_empty_when_no_coupons_present() {
        // When
        sut.handleCouponSyncResult(result: .success(false), pageNumber: 1)

        // Then
        XCTAssertEqual(sut.state, .empty)
    }

    func test_refreshCoupon_updates_state_to_refreshing() {
        // Given
        setUpWithCouponFetched() // we need to have existing data to enter refreshing state

        // When
        sut.refreshCoupons()

        // Then
        XCTAssertEqual(sut.state, .refreshing)
    }

    func test_refreshCoupons_calls_resynchronize_on_syncCoordinator() {
        // Given
        sut = CouponListViewModel(siteID: 123, syncingCoordinator: mockSyncingCoordinator)

        // When
        sut.refreshCoupons()

        // Then
        XCTAssert(mockSyncingCoordinator.spyDidCallResynchronize)
    }

    func test_handleCouponSyncResult_removes_refreshing_when_refresh_completes() {
        // Given
        setUpWithCouponFetched()
        sut.refreshCoupons()

        // When
        sut.handleCouponSyncResult(result: .success(false), pageNumber: 1)

        // Then
        XCTAssertEqual(sut.state, .coupons)
    }

    func test_tableWillDisplayCellAtIndexPath_calls_ensureNextPageIsSynchronized_on_syncCoordinator() {
        // Given
        sut = CouponListViewModel(siteID: 123, syncingCoordinator: mockSyncingCoordinator)

        // When
        sut.tableWillDisplayCell(at: IndexPath(row: 3, section: 0))

        // Then
        XCTAssertTrue(mockSyncingCoordinator.spyDidCallEnsureNextPageIsSynchronized)
        XCTAssertEqual(mockSyncingCoordinator.spyEnsureNextPageIsSynchronizedLastVisibleIndex, 3)
    }

    func test_sync_updates_state_correctly_when_syncing_next_page() {
        // When
        sut.sync(pageNumber: 2, pageSize: 10, reason: nil, onCompletion: nil)

        // Then
        XCTAssertEqual(sut.state, .loadingNextPage)
    }

    func test_state_is_couponsDisabled_if_coupon_setting_returns_false() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveCouponSetting(_, onCompletion):
                onCompletion(.success(false))
            default:
                break
            }
        }
        sut = CouponListViewModel(siteID: 123,
                                  storesManager: stores)

        // When
        let error = NSError(domain: "Test", code: 503, userInfo: nil)
        sut.handleCouponSyncResult(result: .failure(error), pageNumber: 1)

        // Then
        waitUntil {
            self.sut.state == .couponsDisabled
        }
    }

    func test_state_is_coupons_if_enableCoupons_and_synchronizeFirstPage_succeed() async {
        // Given
        let sampleSiteID: Int64 = 123
        mockStorageManager.insertSampleCoupon(readOnlyCoupon: Coupon.fake().copy(siteID: sampleSiteID, couponID: 1, code: "senth"))
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveCouponSetting(_, onCompletion):
                onCompletion(.success(true))
            case let .enableCouponSetting(_, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }
        stores.whenReceivingAction(ofType: CouponAction.self) { action in
            switch action {
            case let .synchronizeCoupons(_, _, _, onCompletion):
                onCompletion(.success(true))
            default:
                break
            }
        }
        sut = CouponListViewModel(siteID: sampleSiteID,
                                  storesManager: stores,
                                  storageManager: mockStorageManager)

        // When
        sut.buildCouponViewModels()
        await sut.enableCoupons()

        // Then
        assertEqual(.coupons, sut.state)
    }

    func test_state_is_couponDisabled_if_enableCoupons_fails() async {
        // Given
        let sampleSiteID: Int64 = 123
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .enableCouponSetting(_, onCompletion):
                let error = NSError(domain: "Test", code: 503, userInfo: nil)
                onCompletion(.failure(error))
            default:
                break
            }
        }
        sut = CouponListViewModel(siteID: sampleSiteID,
                                  storesManager: stores,
                                  storageManager: mockStorageManager)

        // When
        await sut.enableCoupons()

        // Then
        assertEqual(.couponsDisabled, sut.state)
    }

    func test_enableCoupons_when_already_enabling_then_does_not_send_a_second_request() async {
        // Given
        var enableRequests = 0
        var pendingCompletion: ((Result<Void, Error>) -> Void)?
        let firstRequestReceived = expectation(description: "First enable request received")
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            if case let .enableCouponSetting(_, onCompletion) = action {
                enableRequests += 1
                if enableRequests == 1 {
                    pendingCompletion = onCompletion
                    firstRequestReceived.fulfill()
                } else {
                    onCompletion(.failure(NSError(domain: "Test", code: 503, userInfo: nil)))
                }
            }
        }
        sut = CouponListViewModel(siteID: 123,
                                  storesManager: stores,
                                  storageManager: mockStorageManager)
        let firstEnable = Task { await sut.enableCoupons() }
        await fulfillment(of: [firstRequestReceived], timeout: 5)

        // When
        await sut.enableCoupons()
        pendingCompletion?(.failure(NSError(domain: "Test", code: 503, userInfo: nil)))
        await firstEnable.value

        // Then
        XCTAssertEqual(sut.state, .couponsDisabled)
        XCTAssertEqual(enableRequests, 1)
    }

    func test_state_is_coupons_if_coupon_sync_fails_and_coupon_setting_returns_true() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            if case let .retrieveCouponSetting(_, onCompletion) = action {
                onCompletion(.success(true))
            }
        }
        setUpWithCouponFetched(injectedStores: stores)
        sut.viewDidLoad()
        XCTAssertNotEqual(sut.state, .coupons)

        // When
        sut.handleCouponSyncResult(result: .failure(NSError(domain: "Test", code: 503, userInfo: nil)), pageNumber: 1)

        // Then
        waitUntil {
            self.sut.state == .coupons
        }
    }

    func test_state_is_empty_if_coupon_sync_fails_and_coupon_setting_request_fails() {
        // Given
        let stores = MockStoresManager(sessionManager: .makeForTesting())
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            if case let .retrieveCouponSetting(_, onCompletion) = action {
                onCompletion(.failure(NSError(domain: "Test", code: 500, userInfo: nil)))
            }
        }
        sut = CouponListViewModel(siteID: 123,
                                  storesManager: stores,
                                  storageManager: mockStorageManager)
        sut.viewDidLoad()
        XCTAssertNotEqual(sut.state, .empty)

        // When
        sut.handleCouponSyncResult(result: .failure(NSError(domain: "Test", code: 503, userInfo: nil)), pageNumber: 1)

        // Then
        waitUntil {
            self.sut.state == .empty
        }
    }

    func test_state_is_empty_when_all_coupons_gets_deleted() {
        // Given
        mockStorageManager.insertSampleCoupon(readOnlyCoupon: Coupon.fake().copy(siteID: 123, couponID: 1, code: "riset"))
        sut = CouponListViewModel(siteID: 123, storageManager: mockStorageManager)
        assertEqual(.coupons, sut.state)

        // When
        mockStorageManager.reset()
        sut.buildCouponViewModels()

        // Then
        assertEqual(.empty, sut.state)
    }

    func test_buildCouponViewModels_ignores_coupons_with_zero_id_or_empty_code() {
        // Given
        let validCoupon = Coupon.fake().copy(siteID: 123, couponID: 1, code: "VALID")
        let zeroIdCoupon = Coupon.fake().copy(siteID: 123, couponID: 0, code: "ZERO_ID")
        let emptyCodeCoupon = Coupon.fake().copy(siteID: 123, couponID: 2, code: "")

        mockStorageManager.insertSampleCoupon(readOnlyCoupon: validCoupon)
        mockStorageManager.insertSampleCoupon(readOnlyCoupon: zeroIdCoupon)
        mockStorageManager.insertSampleCoupon(readOnlyCoupon: emptyCodeCoupon)

        sut = CouponListViewModel(siteID: 123, storageManager: mockStorageManager)

        // When
        sut.buildCouponViewModels()

        // Then
        XCTAssertEqual(sut.couponViewModels.count, 1)
        XCTAssertEqual(sut.couponViewModels.first?.id, "\(validCoupon.couponID)")
        XCTAssertEqual(sut.state, .coupons)
    }

    func test_buildCouponViewModels_deduplicates_coupons_with_same_id() {
        // Given
        let firstCoupon = Coupon.fake().copy(siteID: 123, couponID: 10, code: "FIRST")
        let duplicateIdCoupon = Coupon.fake().copy(siteID: 123, couponID: 10, code: "SECOND")

        mockStorageManager.insertSampleCoupon(readOnlyCoupon: firstCoupon)
        mockStorageManager.insertSampleCoupon(readOnlyCoupon: duplicateIdCoupon)

        sut = CouponListViewModel(siteID: 123, storageManager: mockStorageManager)

        // When
        sut.buildCouponViewModels()

        // Then
        XCTAssertEqual(sut.couponViewModels.count, 1)
        XCTAssertEqual(sut.couponViewModels.first?.id, "\(firstCoupon.couponID)")
        XCTAssertEqual(sut.state, .coupons)
    }

    func test_buildCouponViewModels_sets_empty_state_when_all_coupons_filtered_out() {
        // Given
        let invalidCoupon = Coupon.fake().copy(siteID: 123, couponID: 0, code: "")
        mockStorageManager.insertSampleCoupon(readOnlyCoupon: invalidCoupon)

        sut = CouponListViewModel(siteID: 123, storageManager: mockStorageManager)

        // When
        sut.buildCouponViewModels()

        // Then
        XCTAssertTrue(sut.couponViewModels.isEmpty)
        XCTAssertEqual(sut.state, .empty)
    }

    // MARK: - Search and pagination

    func test_updateSearchQuery_when_typing_then_debounces_trims_and_ignores_unchanged_or_whitespace_queries() {
        // Given
        sut = makeSUT(stores: makeStores(), searchDebounceNanoseconds: 50_000_000)

        // When: whitespace-only when not searching
        sut.updateSearchQuery("   ")

        // Then
        XCTAssertEqual(sut.state, .empty)
        XCTAssertTrue(searchRequests.isEmpty)

        // When: rapid typing
        sut.updateSearchQuery("sh")
        sut.updateSearchQuery(" shirt ")

        // Then: enters loading immediately, fetches only final trimmed query without persisting
        XCTAssertEqual(sut.state, .loading)
        XCTAssertTrue(sut.couponViewModels.isEmpty)
        XCTAssertTrue(searchRequests.isEmpty)
        waitUntil { self.searchRequests.count == 1 }
        XCTAssertEqual(searchRequests.first?.keyword, "shirt")
        XCTAssertEqual(searchRequests.first?.shouldPersistResults, false)

        completeLastSearch(with: .success([makeCoupon(id: 1, code: "shirt")]))
        waitUntil { self.sut.state == .coupons }

        // When: trailing space leaves trimmed query unchanged
        sut.updateSearchQuery("shirt ")

        // Then
        XCTAssertEqual(searchRequests.count, 1)
        XCTAssertEqual(sut.couponViewModels.count, 1)
    }

    func test_updateSearchQuery_when_cleared_then_restores_cached_coupons_without_resync() {
        // Given
        mockStorageManager.insertSampleCoupon(readOnlyCoupon: makeCoupon(id: 1, code: "all"))
        sut = makeSUT(stores: makeStores(), syncingCoordinator: mockSyncingCoordinator)
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        completeLastSearch(with: .success([]))
        waitUntil { self.sut.state == .emptySearchResults(query: "shirt") }

        // When
        sut.updateSearchQuery("")

        // Then
        XCTAssertEqual(sut.state, .coupons)
        XCTAssertEqual(sut.couponViewModels.count, 1)
        XCTAssertFalse(mockSyncingCoordinator.spyDidCallResynchronize)
    }

    func test_updateSearchQuery_when_cleared_with_empty_cache_then_clears_rows_and_resynchronizes() {
        // Given
        sut = makeSUT(stores: makeStores(), syncingCoordinator: mockSyncingCoordinator)
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        completeLastSearch(with: .success([makeCoupon(id: 1, code: "shirt")]))
        waitUntil { self.sut.state == .coupons }

        // When
        sut.updateSearchQuery("")

        // Then
        XCTAssertTrue(mockSyncingCoordinator.spyDidCallResynchronize)
        XCTAssertTrue(sut.couponViewModels.isEmpty)
        XCTAssertNil(sut.coupon(at: IndexPath(row: 0, section: 0)))
    }

    func test_submitSearch_when_debounce_is_pending_then_searches_immediately() {
        // Given
        sut = makeSUT(stores: makeStores(), searchDebounceNanoseconds: 10_000_000_000)
        sut.updateSearchQuery("shirt")

        // When
        sut.submitSearch("shirt")

        // Then
        waitUntil { self.searchRequests.count == 1 }
    }

    func test_submitSearch_when_first_page_fails_then_shows_search_failure_without_notice() {
        // Given
        sut = makeSUT(stores: makeStores())
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }

        // When
        completeLastSearch(with: .failure(NSError(domain: "Test", code: 503)))

        // Then
        waitUntil { self.sut.state == .searchFailed }
        XCTAssertTrue(receivedNotices.isEmpty)
    }

    func test_submitSearch_when_search_failed_then_searches_same_query_again() {
        // Given
        sut = makeSUT(stores: makeStores())
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        completeLastSearch(with: .failure(NSError(domain: "Test", code: 503)))
        waitUntil { self.sut.state == .searchFailed }

        // When
        sut.submitSearch("shirt")

        // Then
        waitUntil { self.searchRequests.count == 2 }
        XCTAssertEqual(searchRequests.last?.keyword, "shirt")
    }

    func test_submitSearch_when_results_of_same_query_are_shown_then_keeps_them() {
        // Given
        sut = makeSUT(stores: makeStores())
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        completeLastSearch(with: .success([makeCoupon(id: 1, code: "shirt")]))
        waitUntil { self.sut.state == .coupons }

        // When
        sut.submitSearch("shirt")

        // Then
        XCTAssertEqual(sut.state, .coupons)
        XCTAssertEqual(sut.couponViewModels.count, 1)
    }

    func test_search_when_superseded_then_ignores_late_failure_and_keeps_latest_results() {
        // Given
        sut = makeSUT(stores: makeStores())
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        sut.submitSearch("hat")
        waitUntil { self.searchRequests.count == 2 }

        // When
        searchRequests[0].complete(.failure(NSError(domain: "Test", code: 503)))
        searchRequests[1].complete(.success([makeCoupon(id: 2, code: "hat")]))

        // Then
        waitUntil { self.sut.state == .coupons }
        settleMainActor()
        XCTAssertEqual(sut.couponViewModels.count, 1)
        XCTAssertEqual(sut.coupon(at: IndexPath(row: 0, section: 0))?.code, "hat")
        XCTAssertTrue(receivedNotices.isEmpty)
    }

    func test_refreshCoupons_when_paginated_search_then_replaces_results_resets_paging_and_keeps_results_on_failure() {
        // Given
        sut = makeSUT(stores: makeStores())
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        completeLastSearch(with: .success(makeCoupons(ids: 1...25)))
        waitUntil { self.sut.couponViewModels.count == 25 }
        sut.tableWillDisplayCell(at: IndexPath(row: 24, section: 0))
        waitUntil { self.searchRequests.count == 2 }
        completeLastSearch(with: .success(makeCoupons(ids: 26...26)))
        waitUntil { self.sut.couponViewModels.count == 26 }

        // When: pull-to-refresh succeeds with a full page
        sut.refreshCoupons()
        XCTAssertEqual(sut.state, .refreshing)
        waitUntil { self.searchRequests.count == 3 }
        XCTAssertEqual(searchRequests[2].pageNumber, 1)
        completeLastSearch(with: .success(makeCoupons(ids: 100...124)))

        // Then: results are replaced and pagination resets to page 2
        waitUntil { self.sut.couponViewModels.count == 25 }
        XCTAssertEqual(sut.state, .coupons)
        sut.tableWillDisplayCell(at: IndexPath(row: 24, section: 0))
        waitUntil { self.searchRequests.count == 4 }
        XCTAssertEqual(searchRequests[3].pageNumber, 2)
        completeLastSearch(with: .success([]))
        waitUntil { self.sut.state == .coupons }

        // When: refresh fails
        sut.refreshCoupons()
        waitUntil { self.searchRequests.count == 5 }
        completeLastSearch(with: .failure(NSError(domain: "Test", code: 503)))

        // Then: keeps existing results and shows search error notice
        waitUntil { self.receivedNotices.count == 1 }
        XCTAssertEqual(sut.couponViewModels.count, 25)
        XCTAssertEqual(sut.state, .coupons)
        XCTAssertEqual(receivedNotices.first?.title, "Searching coupons failed")
    }

    func test_tableWillDisplayCell_when_searching_then_paginates_handles_failure_and_stops_on_short_page() {
        // Given
        sut = makeSUT(stores: makeStores())
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        completeLastSearch(with: .success(makeCoupons(ids: 1...25)))
        waitUntil { self.sut.couponViewModels.count == 25 }

        // When: duplicate scroll triggers only one page-2 request, which fails
        sut.tableWillDisplayCell(at: IndexPath(row: 24, section: 0))
        sut.tableWillDisplayCell(at: IndexPath(row: 24, section: 0))
        waitUntil { self.searchRequests.count == 2 }
        XCTAssertEqual(sut.state, .loadingNextPage)
        completeLastSearch(with: .failure(NSError(domain: "Test", code: 503)))

        // Then: keeps page-1 results and notifies
        waitUntil { self.receivedNotices.count == 1 }
        XCTAssertEqual(sut.couponViewModels.count, 25)
        XCTAssertEqual(sut.state, .coupons)
        XCTAssertEqual(receivedNotices.first?.title, "Searching coupons failed")

        // When: retry loads a short page
        sut.tableWillDisplayCell(at: IndexPath(row: 24, section: 0))
        waitUntil { self.searchRequests.count == 3 }
        completeLastSearch(with: .success(makeCoupons(ids: 26...26)))

        // Then: appends and stops paginating after short page
        waitUntil { self.sut.couponViewModels.count == 26 }
        sut.tableWillDisplayCell(at: IndexPath(row: 25, section: 0))
        XCTAssertEqual(sut.state, .coupons)
        XCTAssertEqual(searchRequests.count, 3)
    }

    func test_submitSearch_when_next_page_in_flight_then_ignores_late_page() {
        // Given
        sut = makeSUT(stores: makeStores())
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        completeLastSearch(with: .success(makeCoupons(ids: 1...25)))
        waitUntil { self.sut.couponViewModels.count == 25 }
        sut.tableWillDisplayCell(at: IndexPath(row: 24, section: 0))
        waitUntil { self.searchRequests.count == 2 }

        // When
        sut.submitSearch("hat")
        waitUntil { self.searchRequests.count == 3 }
        searchRequests[1].complete(.success(makeCoupons(ids: 26...30)))
        searchRequests[2].complete(.success(makeCoupons(ids: 40...40)))

        // Then
        waitUntil { self.sut.couponViewModels.count == 1 }
        XCTAssertEqual(sut.coupon(at: IndexPath(row: 0, section: 0))?.couponID, 40)
    }

    func test_sync_when_unfiltered_updates_occur_during_search_then_keeps_search_results() {
        // Given
        sut = makeSUT(stores: makeStores())
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        completeLastSearch(with: .success([makeCoupon(id: 1, code: "shirt")]))
        waitUntil { self.sut.state == .coupons }

        // When
        mockStorageManager.insertSampleCoupon(readOnlyCoupon: makeCoupon(id: 7, code: "stored"))
        sut.handleCouponSyncResult(result: .failure(NSError(domain: "Test", code: 503)), pageNumber: 1)
        settleMainActor()

        // Then: search results stay, and clearing the search reveals the stored coupon
        XCTAssertEqual(sut.state, .coupons)
        XCTAssertEqual(sut.coupon(at: IndexPath(row: 0, section: 0))?.code, "shirt")
        sut.updateSearchQuery("")
        XCTAssertEqual(sut.coupon(at: IndexPath(row: 0, section: 0))?.code, "stored")
    }

    func test_sync_when_coupons_are_disabled_during_search_then_clears_results_and_shows_disabled_state() {
        // Given
        sut = makeSUT(stores: makeStores(couponSettingEnabled: false))
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        completeLastSearch(with: .success([makeCoupon(id: 1, code: "shirt")]))
        waitUntil { self.sut.state == .coupons }

        // When
        sut.handleCouponSyncResult(result: .failure(NSError(domain: "Test", code: 503)), pageNumber: 1)

        // Then
        waitUntil { self.sut.state == .couponsDisabled }
        XCTAssertTrue(sut.couponViewModels.isEmpty)
    }

    func test_enableCoupons_when_search_starts_before_it_finishes_then_keeps_search_results() {
        // Given
        var completeEnabling: ((Result<Void, Error>) -> Void)?
        let stores = makeStores()
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            if case let .enableCouponSetting(_, onCompletion) = action {
                completeEnabling = onCompletion
            }
        }
        sut = makeSUT(stores: stores)
        Task { await sut.enableCoupons() }
        waitUntil { completeEnabling != nil }
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }
        completeLastSearch(with: .success([makeCoupon(id: 1, code: "shirt")]))
        waitUntil { self.sut.state == .coupons }

        // When
        completeEnabling?(.success(()))
        settleMainActor()

        // Then
        XCTAssertEqual(sut.state, .coupons)
    }

    func test_storage_change_when_coupons_are_disabled_then_keeps_disabled_state() {
        // Given
        sut = makeSUT(stores: makeStores(couponSettingEnabled: false))
        sut.handleCouponSyncResult(result: .failure(NSError(domain: "Test", code: 503)), pageNumber: 1)
        waitUntil { self.sut.state == .couponsDisabled }

        // When
        mockStorageManager.insertSampleCoupon(readOnlyCoupon: makeCoupon(id: 7, code: "stored"))
        settleMainActor()

        // Then
        XCTAssertEqual(sut.state, .couponsDisabled)
    }

    func test_coupon_at_indexPath_when_invalid_and_duplicate_coupons_are_filtered_out_then_returns_displayed_coupon() {
        // Given
        sut = makeSUT(stores: makeStores())
        sut.submitSearch("shirt")
        waitUntil { self.searchRequests.count == 1 }

        // When
        completeLastSearch(with: .success([
            makeCoupon(id: 0, code: "zero-id"),
            makeCoupon(id: 2, code: "first"),
            makeCoupon(id: 2, code: "duplicate"),
            makeCoupon(id: 3, code: ""),
            makeCoupon(id: 4, code: "selected")
        ]))

        // Then
        waitUntil { self.sut.couponViewModels.count == 2 }
        XCTAssertEqual(sut.coupon(at: IndexPath(row: 0, section: 0))?.code, "first")
        XCTAssertEqual(sut.coupon(at: IndexPath(row: 1, section: 0))?.code, "selected")
        XCTAssertNil(sut.coupon(at: IndexPath(row: 2, section: 0)))
    }

    // MARK: - Search test helpers

    /// A search dispatched to the store. Completing it twice is a no-op, so a continuation resumes only once.
    ///
    private final class SearchRequest {
        let keyword: String
        let pageNumber: Int
        let shouldPersistResults: Bool
        private let onCompletion: (Result<[Coupon], Error>) -> Void
        private var isCompleted = false

        init(keyword: String, pageNumber: Int, shouldPersistResults: Bool, onCompletion: @escaping (Result<[Coupon], Error>) -> Void) {
            self.keyword = keyword
            self.pageNumber = pageNumber
            self.shouldPersistResults = shouldPersistResults
            self.onCompletion = onCompletion
        }

        func complete(_ result: Result<[Coupon], Error>) {
            guard !isCompleted else { return }
            isCompleted = true
            onCompletion(result)
        }
    }

    private func settleMainActor() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }

    private func makeCoupon(id: Int64, code: String) -> Coupon {
        Coupon.fake().copy(siteID: 123, couponID: id, code: code)
    }

    private func makeCoupons(ids: ClosedRange<Int64>) -> [Coupon] {
        ids.map { makeCoupon(id: $0, code: "code\($0)") }
    }

    private func makeStores(couponSettingEnabled: Bool = true) -> MockStoresManager {
        let stores = MockStoresManager(sessionManager: .makeForTesting(authenticated: true))
        stores.whenReceivingAction(ofType: SettingAction.self) { action in
            switch action {
            case let .retrieveCouponSetting(_, onCompletion):
                onCompletion(.success(couponSettingEnabled))
            case let .enableCouponSetting(_, onCompletion):
                onCompletion(.success(()))
            default:
                break
            }
        }
        stores.whenReceivingAction(ofType: CouponAction.self) { [weak self] action in
            if case let .searchCoupons(_, keyword, pageNumber, _, shouldPersistResults, onCompletion) = action {
                self?.searchRequests.append(SearchRequest(keyword: keyword,
                                                          pageNumber: pageNumber,
                                                          shouldPersistResults: shouldPersistResults,
                                                          onCompletion: onCompletion))
            }
        }
        return stores
    }

    private func makeSUT(stores: MockStoresManager,
                         syncingCoordinator: SyncingCoordinatorProtocol? = nil,
                         searchDebounceNanoseconds: UInt64 = 0) -> CouponListViewModel {
        let viewModel = CouponListViewModel(siteID: 123,
                                            syncingCoordinator: syncingCoordinator,
                                            storesManager: stores,
                                            storageManager: mockStorageManager,
                                            searchDebounceNanoseconds: searchDebounceNanoseconds)
        viewModel.notice
            .sink { [weak self] notice in self?.receivedNotices.append(notice) }
            .store(in: &cancellables)
        return viewModel
    }

    private func completeLastSearch(with result: Result<[Coupon], Error>, file: StaticString = #filePath, line: UInt = #line) {
        guard let request = searchRequests.last else {
            return XCTFail("Expected a search request", file: file, line: line)
        }
        request.complete(result)
    }
}
