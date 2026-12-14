import XCTest
import Synchronization
import YosemiteTestHelpers
@testable import Yosemite
@testable import Networking
@testable import NetworkingCore
@testable import Storage

/// StatsStoreV4Tests Unit Tests
///
final class StatsStoreV4Tests: XCTestCase {

    /// Mock Dispatcher!
    ///
    private var dispatcher: Dispatcher!

    /// Mock Network: Allows us to inject predefined responses!
    ///
    private var network: MockNetwork!

    /// Mock Storage: InMemory
    ///
    private var storageManager: MockStorageManager!

    /// Convenience Property: Returns the StorageType associated with the main thread.
    ///
    private var viewStorage: StorageType {
        return storageManager.viewStorage
    }

    /// Dummy Site ID
    ///
    private let sampleSiteID: Int64 = 123


    override func setUp() {
        super.setUp()
        dispatcher = Dispatcher()
        storageManager = MockStorageManager()
        network = MockNetwork()
    }

    // MARK: - Queued persistence lifetime

    func test_upsertStoredOrderStats_when_store_is_released_before_write_then_skips_write() {
        // Given
        let deferredStorage = MockDeferredStatsStorageManager(storageManager: storageManager)
        var store: StatsStoreV4? = StatsStoreV4(dispatcher: dispatcher, storageManager: deferredStorage, network: network)
        weak let releasedStore = store
        let completion = expectation(description: "Queued write completes even when the store is released")
        store?.upsertStoredOrderStats(readOnlyStats: sampleStats(), timeRange: .thisYear) {
            completion.fulfill()
        }
        XCTAssertTrue(deferredStorage.hasPendingWrite)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4.self), 0)

        // When
        store = nil
        XCTAssertNil(releasedStore)
        deferredStorage.performPendingWrite()

        // Then
        XCTAssertFalse(deferredStorage.hasPendingWrite)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4.self), 0)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4Totals.self), 0)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4Interval.self), 0)
        wait(for: [completion], timeout: 5)
    }

    func test_upsertStoredOrderStats_when_store_is_alive_during_write_then_persists_stats() {
        // Given
        let deferredStorage = MockDeferredStatsStorageManager(storageManager: storageManager)
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: deferredStorage, network: network)
        let stats = sampleStats()
        let completion = expectation(description: "Queued write completes while the store is alive")
        store.upsertStoredOrderStats(readOnlyStats: stats, timeRange: .thisYear) {
            completion.fulfill()
        }
        XCTAssertTrue(deferredStorage.hasPendingWrite)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4.self), 0)

        // When
        withExtendedLifetime(store) {
            deferredStorage.performPendingWrite()
        }

        // Then
        XCTAssertFalse(deferredStorage.hasPendingWrite)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4Totals.self), 2)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4Interval.self), 1)
        assertEqual(stats, viewStorage.firstObject(ofType: Storage.OrderStatsV4.self)?.toReadOnly())
        wait(for: [completion], timeout: 5)
    }

    // MARK: - StatsActionV4.retrieveStats

    /// Verifies that `StatsActionV4.retrieveStats` effectively persists any retrieved OrderStatsV4.
    ///
    func test_retrieveStats_effectively_persists_retrieved_stats() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "reports/revenue/stats", filename: "order-stats-v4-year")
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4.self), 0)

        // When
        let result: Result<Void, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveStats(siteID: self.sampleSiteID,
                                                     timeRange: .thisYear,
                                                     timeZone: .current,
                                                     earliestDateToInclude: DateFormatter.dateFromString(with: "2018-06-23T17:06:55"),
                                                     latestDateToInclude: DateFormatter.dateFromString(with: "2018-06-23T17:06:55"),
                                                     quantity: 2,
                                                     forceRefresh: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.OrderStatsV4Interval.self), 1)
        let readOnlyOrderStats = viewStorage.firstObject(ofType: Storage.OrderStatsV4.self)?.toReadOnly()
        assertEqual(sampleStats(), readOnlyOrderStats)
    }

    /// Verifies that `StatsActionV4.retrieveStats` returns an error whenever there is an error response from the backend.
    ///
    func test_retrieveStats_returns_error_upon_reponse_error() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "reports/revenue/stats", filename: "generic_error")

        // When
        let result: Result<Void, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveStats(siteID: self.sampleSiteID,
                                                     timeRange: .thisYear,
                                                     timeZone: .current,
                                                     earliestDateToInclude: DateFormatter.dateFromString(with: "2018-06-23T17:06:55"),
                                                     latestDateToInclude: DateFormatter.dateFromString(with: "2018-06-23T17:06:55"),
                                                     quantity: 2,
                                                     forceRefresh: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `StatsActionV4.retrieveStats` returns an error whenever there is no backend response.
    ///
    func test_retrieveStats_returns_error_upon_empty_response() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Void, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveStats(siteID: self.sampleSiteID,
                                                     timeRange: .thisYear,
                                                     timeZone: .current,
                                                     earliestDateToInclude: DateFormatter.dateFromString(with: "2018-06-23T17:06:55"),
                                                     latestDateToInclude: DateFormatter.dateFromString(with: "2018-06-23T17:06:55"),
                                                     quantity: 2,
                                                     forceRefresh: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    // MARK: - StatsActionV4.retrieveSiteVisitStats


    /// Verifies that `StatsActionV4.retrieveSiteVisitStats` effectively persists any retrieved SiteVisitStats.
    ///
    func test_retrieveSiteVisitStats_effectively_persists_retrieved_stats() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "sites/\(sampleSiteID)/stats/visits/", filename: "site-visits")
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStats.self), 0)

        // When
        let result: Result<Void, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteVisitStats(siteID: self.sampleSiteID,
                                                              siteTimezone: .current,
                                                              timeRange: .thisWeek,
                                                              latestDateToInclude: DateFormatter.dateFromString(with: "2018-08-06T17:06:55")) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStats.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStatsItem.self), 2)
        let readOnlySiteVisitStats = viewStorage.firstObject(ofType: Storage.SiteVisitStats.self)?.toReadOnly()
        XCTAssertEqual(readOnlySiteVisitStats, sampleSiteVisitStats())
    }

    /// Verifies that `StatsActionV4.retrieveSiteVisitStats` effectively persists any updated SiteVisitStatsItems.
    ///
    func test_retrieveSiteVisitStats_effectively_persists_updated_items() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStats.self), 0)
        store.upsertStoredSiteVisitStats(readOnlyStats: sampleSiteVisitStats(), timeRange: .thisYear)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStats.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStatsItem.self), 2)
        network.simulateResponse(requestUrlSuffix: "sites/\(sampleSiteID)/stats/visits/", filename: "site-visits-alt")

        // When
        let result: Result<Void, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteVisitStats(siteID: self.sampleSiteID,
                                                              siteTimezone: .current,
                                                              timeRange: .thisYear,
                                                              latestDateToInclude: DateFormatter.dateFromString(with: "2018-08-06T17:06:55")) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStats.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStatsItem.self), 2)
        let readOnlySiteVisitStats = viewStorage.firstObject(ofType: Storage.SiteVisitStats.self)?.toReadOnly()
        XCTAssertEqual(readOnlySiteVisitStats, sampleSiteVisitStatsMutated())
    }

    /// Verifies that `StatsActionV4.retrieveSiteVisitStats` returns an error whenever there is an error response from the backend.
    ///
    func test_retrieveSiteVisitStats_returns_error_upon_reponse_error() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "sites/\(sampleSiteID)/stats/visits/", filename: "generic_error")

        // When
        let result: Result<Void, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteVisitStats(siteID: self.sampleSiteID,
                                                              siteTimezone: .current,
                                                              timeRange: .thisYear,
                                                              latestDateToInclude: DateFormatter.dateFromString(with: "2018-08-06T17:06:55")) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `StatsActionV4.retrieveSiteVisitStats` returns an error whenever there is no backend response.
    ///
    func test_retrieveSiteVisitStats_returns_error_upon_empty_response() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Void, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteVisitStats(siteID: self.sampleSiteID,
                                                              siteTimezone: .current,
                                                              timeRange: .thisYear,
                                                              latestDateToInclude: DateFormatter.dateFromString(with: "2018-08-06T17:06:55")) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `upsertStoredSiteVisitStats` effectively inserts a new SiteVisitStats, with the specified payload.
    ///
    func test_upsertStoredSiteVisitStats_effectively_persists_new_SiteVisitStats() {
        let statsStore = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let remoteSiteVisitStats = sampleSiteVisitStats()
        let timeRange = StatsTimeRangeV4.thisYear

        XCTAssertNil(viewStorage.loadSiteVisitStats(granularity: StatGranularity.year.rawValue, timeRange: timeRange.rawValue))
        statsStore.upsertStoredSiteVisitStats(readOnlyStats: remoteSiteVisitStats, timeRange: timeRange)

        let storageSiteVisitStats = viewStorage.loadSiteVisitStats(granularity: StatGranularity.year.rawValue, timeRange: timeRange.rawValue)
        XCTAssertEqual(storageSiteVisitStats?.toReadOnly(), remoteSiteVisitStats)
    }

    /// Verifies that `upsertStoredSiteVisitStats` does not produce duplicate entries.
    ///
    func test_upsertStoredSiteVisitStats_effectively_updates_preexistant_SiteVisitStats() {
        let statsStore = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let timeRange = StatsTimeRangeV4.thisYear

        XCTAssertNil(viewStorage.loadSiteVisitStats(granularity: StatGranularity.year.rawValue, timeRange: timeRange.rawValue))
        statsStore.upsertStoredSiteVisitStats(readOnlyStats: sampleSiteVisitStats(), timeRange: timeRange)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStats.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStatsItem.self), 2)
        statsStore.upsertStoredSiteVisitStats(readOnlyStats: sampleSiteVisitStatsMutated(), timeRange: timeRange)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStats.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteVisitStatsItem.self), 2)

        let expectedSiteVisitStats = sampleSiteVisitStatsMutated()
        let storageSiteVisitStats = viewStorage.loadSiteVisitStats(granularity: StatGranularity.year.rawValue, timeRange: timeRange.rawValue)
        XCTAssertEqual(storageSiteVisitStats?.toReadOnly(), expectedSiteVisitStats)
    }

    // MARK: - StatsActionV4.retrieveTopEarnerStats

    /// Verifies that `StatsActionV4.retrieveTopEarnerStats` effectively persists any retrieved TopEarnerStats.
    ///
    func test_retrieveTopEarnerStats_effectively_persists_retrieved_stats() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "reports/products", filename: "reports-products")
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.TopEarnerStats.self), 0)

        // When
        let result: Result<Networking.TopEarnerStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveTopEarnerStats(siteID: self.sampleSiteID,
                                                              timeRange: .thisYear,
                                                              timeZone: .current,
                                                              earliestDateToInclude: DateFormatter.dateFromString(with: "2020-01-01T00:00:00"),
                                                              latestDateToInclude: DateFormatter.dateFromString(with: "2020-07-22T12:00:00"),
                                                              quantity: 2,
                                                              forceRefresh: false,
                                                              saveInStorage: true) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.TopEarnerStats.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.TopEarnerStatsItem.self), 2)

        let readOnlyTopEarnerStats = viewStorage.firstObject(ofType: Storage.TopEarnerStats.self)?.toReadOnly()
        assertEqual(sampleTopEarnerStats(), readOnlyTopEarnerStats)
    }

    /// Verifies that `StatsActionV4.retrieveTopEarnerStats` makes a network request with the given quantity parameter.
    ///
    func test_retrieveTopEarnerStats_makes_network_request_with_given_quantity_parameter() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let quantity = 6
        let _: Void = try waitForStats { promise in
            let action = StatsActionV4.retrieveTopEarnerStats(siteID: self.sampleSiteID,
                                                              timeRange: .thisYear,
                                                              timeZone: .current,
                                                              earliestDateToInclude: DateFormatter.dateFromString(with: "2020-01-01T00:00:00"),
                                                              latestDateToInclude: DateFormatter.dateFromString(with: "2020-07-22T12:00:00"),
                                                              quantity: quantity,
                                                              forceRefresh: false,
                                                              saveInStorage: true) { _ in
                promise(())
            }
            store.onAction(action)
        }

        // Then
        let expectedQuantityParam = "per_page=\(quantity)"
        XCTAssertEqual(network.queryParameters?.contains(expectedQuantityParam), true)
    }

    /// Verifies that `StatsActionV4.retrieveStats` makes a network request with the given `force_cache_refresh` parameter if `forceRefresh` is true.
    ///
    func test_retrieveStats_makes_network_request_with_given_force_cache_rerefresh_parameter_if_forceRefresh_is_true() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let _: Void = try waitForStats { promise in
            let action = StatsActionV4.retrieveStats(siteID: self.sampleSiteID,
                                                     timeRange: .thisMonth,
                                                     timeZone: .current,
                                                     earliestDateToInclude: .init(),
                                                     latestDateToInclude: .init(),
                                                     quantity: 1,
                                                     forceRefresh: true) { _ in
                promise(())
            }
            store.onAction(action)
        }

        // Then
        let forceCacheRefreshValue = try XCTUnwrap(network.queryParametersDictionary?["force_cache_refresh"] as? Bool)
        XCTAssertTrue(forceCacheRefreshValue)
    }

    /// Verifies that `StatsActionV4.retrieveStats` makes a network request without the `force_cache_refresh` parameter if `forceRefresh` is false.
    ///
    func test_retrieveStats_makes_network_request_without_force_cache_rerefresh_parameter_if_forceRefresh_is_false() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let _: Void = try waitForStats { promise in
            let action = StatsActionV4.retrieveStats(siteID: self.sampleSiteID,
                                                     timeRange: .thisMonth,
                                                     timeZone: .current,
                                                     earliestDateToInclude: .init(),
                                                     latestDateToInclude: .init(),
                                                     quantity: 1,
                                                     forceRefresh: false) { _ in
                promise(())
            }
            store.onAction(action)
        }

        // Then
        let forceCacheRefreshValue = network.queryParametersDictionary?["force_cache_refresh"]
        XCTAssertNil(forceCacheRefreshValue)
    }

    /// Verifies that `StatsActionV4.retrieveTopEarnerStats` effectively persists any updated TopEarnerStatsItems.
    ///
    func test_retrieveTopEarnerStats_effectively_persists_updated_items() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "reports/products", filename: "reports-products-alt")
        store.upsertStoredTopEarnerStats(readOnlyStats: sampleTopEarnerStats())

        // When
        let result: Result<Networking.TopEarnerStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveTopEarnerStats(siteID: self.sampleSiteID,
                                                              timeRange: .thisYear,
                                                              timeZone: .current,
                                                              earliestDateToInclude: DateFormatter.dateFromString(with: "2020-01-01T00:00:00"),
                                                              latestDateToInclude: DateFormatter.dateFromString(with: "2020-07-22T12:00:00"),
                                                              quantity: 2,
                                                              forceRefresh: false,
                                                              saveInStorage: true) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.TopEarnerStats.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.TopEarnerStatsItem.self), 2)

        let readOnlyTopEarnerStats = viewStorage.firstObject(ofType: Storage.TopEarnerStats.self)?.toReadOnly()
        XCTAssertEqual(readOnlyTopEarnerStats, sampleTopEarnerStatsMutated())
    }

    /// Verifies that `StatsActionV4.retrieveTopEarnerStats` returns an error whenever there is an error response from the backend.
    ///
    func test_retrieveTopEarnerStats_returns_error_upon_response_error() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "sites/\(sampleSiteID)/stats/top-earners/", filename: "generic_error")

        // When
        let result: Result<Networking.TopEarnerStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveTopEarnerStats(siteID: self.sampleSiteID,
                                                              timeRange: .thisMonth,
                                                              timeZone: .current,
                                                              earliestDateToInclude: Date(),
                                                              latestDateToInclude: Date(),
                                                              quantity: 3,
                                                              forceRefresh: false,
                                                              saveInStorage: true) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `StatsActionV4.retrieveTopEarnerStats` returns an error whenever there is no backend response.
    ///
    func test_retrieveTopEarnerStats_returns_error_upon_empty_response() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Networking.TopEarnerStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveTopEarnerStats(siteID: self.sampleSiteID,
                                                              timeRange: .thisMonth,
                                                              timeZone: .current,
                                                              earliestDateToInclude: Date(),
                                                              latestDateToInclude: Date(),
                                                              quantity: 3,
                                                              forceRefresh: false,
                                                              saveInStorage: true) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `upsertStoredTopEarnerStats` effectively inserts a new TopEarnerStats, with the specified payload.
    ///
    func test_upsertStoredTopEarnerStats_effectively_persists_new_TopEarnersStats() {
        let statsStore = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        let remoteTopEarnersStats = sampleTopEarnerStats()

        XCTAssertNil(viewStorage.loadTopEarnerStats(date: "2020", granularity: StatGranularity.year.rawValue))
        statsStore.upsertStoredTopEarnerStats(readOnlyStats: remoteTopEarnersStats)

        let storageTopEarnersStats = viewStorage.loadTopEarnerStats(date: "2020", granularity: StatGranularity.year.rawValue)
        XCTAssertEqual(storageTopEarnersStats?.toReadOnly(), remoteTopEarnersStats)
    }

    /// Verifies that `upsertStoredTopEarnerStats` does not produce duplicate entries.
    ///
    func test_upsertStoredTopEarnerStats_effectively_updates_preexistant_TopEarnersStats() {
        let statsStore = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        XCTAssertNil(viewStorage.loadTopEarnerStats(date: "2020", granularity: StatGranularity.week.rawValue))
        statsStore.upsertStoredTopEarnerStats(readOnlyStats: sampleTopEarnerStats())
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.TopEarnerStats.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.TopEarnerStatsItem.self), 2)
        statsStore.upsertStoredTopEarnerStats(readOnlyStats: sampleTopEarnerStatsMutated())
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.TopEarnerStats.self), 1)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.TopEarnerStatsItem.self), 2)

        let expectedTopEarnerStats = sampleTopEarnerStatsMutated()
        let storageTopEarnerStats = viewStorage.loadTopEarnerStats(date: "2020", granularity: StatGranularity.year.rawValue)
        XCTAssertEqual(storageTopEarnerStats?.toReadOnly(), expectedTopEarnerStats)
    }

    // MARK: - StatsStoreV4.retrieveSiteSummaryStats

    /// Verifies that `StatsActionV4.retrieveSiteSummaryStats` returns any retrieved SiteSummaryStats.
    ///
    func test_retrieveSiteSummaryStats_returns_retrieved_stats() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "sites/\(sampleSiteID)/stats/summary/", filename: "site-summary-stats")

        // When
        let result: Result<Networking.SiteSummaryStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteSummaryStats(siteID: self.sampleSiteID,
                                                                siteTimezone: .current,
                                                                period: .day,
                                                                quantity: 1,
                                                                latestDateToInclude: DateFormatter.dateFromString(with: "2022-12-09T17:06:55"),
                                                                saveInStorage: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let siteSummaryStats = try XCTUnwrap(result).get()
        XCTAssertEqual(siteSummaryStats, sampleSiteSummaryStats())
    }

    /// Verifies that `StatsActionV4.retrieveSiteSummaryStats` makes the expected alternate network request for multiple stats periods.
    ///
    func test_retrieveSiteSummaryStats_makes_expected_network_request_for_multiple_periods() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let _: Void = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteSummaryStats(siteID: self.sampleSiteID,
                                                                siteTimezone: .init(identifier: "GMT") ?? .current,
                                                                period: .month,
                                                                quantity: 3,
                                                                latestDateToInclude: DateFormatter.dateFromString(with: "2022-12-31T17:06:55"),
                                                                saveInStorage: false) { _ in
                promise(())
            }
            store.onAction(action)
        }

        // Then
        let request = try XCTUnwrap(network.requestsForResponseData.first as? DotcomRequest)
        XCTAssertEqual(request.path, "sites/\(sampleSiteID)/stats/visits/")
        XCTAssertEqual(request.parameters?["date"] as? String, "2022-12-31")
        XCTAssertEqual(request.parameters?["unit"] as? String, "month")
        XCTAssertEqual(request.parameters?["quantity"] as? String, "3")
    }

    /// Verifies that `StatsActionV4.retrieveSiteSummaryStats` converts and returns SiteSummaryStats for multiple periods.
    ///
    func test_retrieveSiteSummaryStats_returns_retrieved_quarter_stats() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "sites/\(sampleSiteID)/stats/visits/", filename: "site-visits-quarter")

        // When
        let result: Result<Networking.SiteSummaryStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteSummaryStats(siteID: self.sampleSiteID,
                                                                siteTimezone: .current,
                                                                period: .month,
                                                                quantity: 3,
                                                                latestDateToInclude: DateFormatter.dateFromString(with: "2022-12-31T17:06:55"),
                                                                saveInStorage: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let siteSummaryStats = try XCTUnwrap(result).get()
        XCTAssertEqual(siteSummaryStats, sampleSiteSummaryStatsQuarter())
    }

    /// Verifies that `StatsActionV4.retrieveSiteSummaryStats` returns an error whenever there is an error response from the backend.
    ///
    func test_retrieveSiteSummaryStats_returns_error_upon_response_error() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "sites/\(sampleSiteID)/stats/summary/", filename: "generic_error")

        // When
        let result: Result<Networking.SiteSummaryStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteSummaryStats(siteID: self.sampleSiteID,
                                                                siteTimezone: .current,
                                                                period: .day,
                                                                quantity: 1,
                                                                latestDateToInclude: DateFormatter.dateFromString(with: "2022-12-09T17:06:55"),
                                                                saveInStorage: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `StatsActionV4.retrieveSiteSummaryStats` returns an error whenever there is no backend response.
    ///
    func test_retrieveSiteSummaryStats_returns_error_upon_empty_response() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<Networking.SiteSummaryStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteSummaryStats(siteID: self.sampleSiteID,
                                                                siteTimezone: .current,
                                                                period: .day,
                                                                quantity: 1,
                                                                latestDateToInclude: DateFormatter.dateFromString(with: "2022-12-09T17:06:55"),
                                                                saveInStorage: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `StatsActionV4.retrieveSiteSummaryStats` effectively persists any retrieved SiteSummaryStats.
    ///
    func test_retrieveSiteSummaryStats_effectively_persists_retrieved_stats() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "sites/\(sampleSiteID)/stats/summary/", filename: "site-summary-stats")
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSummaryStats.self), 0)

        // When
        let result: Result<Networking.SiteSummaryStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteSummaryStats(siteID: self.sampleSiteID,
                                                                siteTimezone: .current,
                                                                period: .day,
                                                                quantity: 1,
                                                                latestDateToInclude: DateFormatter.dateFromString(with: "2022-12-09T17:06:55"),
                                                                saveInStorage: true) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSummaryStats.self), 1)

        let readOnlySiteSummaryStats = viewStorage.firstObject(ofType: Storage.SiteSummaryStats.self)?.toReadOnly()
        XCTAssertEqual(readOnlySiteSummaryStats, sampleSiteSummaryStats())
    }

    func test_retrieveSiteSummaryStats_when_saving_a_quarter_then_keeps_the_month_ending_on_the_same_day() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "sites/\(sampleSiteID)/stats/visits/", filename: "site-visits-quarter")
        let monthStats = SiteSummaryStats(siteID: sampleSiteID, date: "2022-12-31", period: .month, visitors: 12, views: 24)
        store.upsertStoredSiteSummaryStats(readOnlyStats: monthStats)

        // When
        let result: Result<Networking.SiteSummaryStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveSiteSummaryStats(siteID: self.sampleSiteID,
                                                                siteTimezone: TimeZone(identifier: "GMT") ?? .current,
                                                                period: .month,
                                                                quantity: 3,
                                                                latestDateToInclude: DateFormatter.dateFromString(with: "2022-12-31T23:59:59"),
                                                                saveInStorage: true) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertEqual(try result.get(), sampleSiteSummaryStatsQuarter())
        let quarterDate = StatsStoreV4.summaryStatsDate(latestDate: DateFormatter.dateFromString(with: "2022-12-31T23:59:59"),
                                                        siteTimezone: TimeZone(identifier: "GMT") ?? .current,
                                                        quantity: 3)
        // Quarters are read back across launches, but must not replace the last month's visitors.
        XCTAssertEqual(viewStorage.loadSiteSummaryStats(date: quarterDate, period: StatGranularity.month.rawValue)?.visitors, 243)
        XCTAssertEqual(viewStorage.loadSiteSummaryStats(date: "2022-12-31", period: StatGranularity.month.rawValue)?.toReadOnly(), monthStats)
    }

    /// Verifies that `upsertStoredSiteSummaryStats` does not produce duplicate entries.
    ///
    func test_upsertStoredSiteSummaryStats_effectively_updates_preexistant_SiteSummaryStats() {
        let statsStore = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        XCTAssertNil(viewStorage.loadSiteSummaryStats(date: "2022-12-09", period: StatGranularity.day.rawValue))
        statsStore.upsertStoredSiteSummaryStats(readOnlyStats: sampleSiteSummaryStats())
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSummaryStats.self), 1)
        statsStore.upsertStoredSiteSummaryStats(readOnlyStats: sampleSiteSummaryStatsMutated())
        XCTAssertEqual(viewStorage.countObjects(ofType: Storage.SiteSummaryStats.self), 1)

        let expectedSiteSummaryStats = sampleSiteSummaryStatsMutated()
        let storageSiteSummaryStats = viewStorage.loadSiteSummaryStats(date: "2022-12-09", period: StatGranularity.day.rawValue)
        XCTAssertEqual(storageSiteSummaryStats?.toReadOnly(), expectedSiteSummaryStats)
    }

    // MARK: - StatsStoreV4.retrieveProductBundleStats

    /// Verifies that `StatsActionV4.retrieveProductBundleStats` returns the retrieved bundle stats.
    ///
    func test_retrieveProductBundleStats_returns_retrieved_stats() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "reports/bundles/stats", filename: "product-bundle-stats")

        // When
        let result: Result<ProductBundleStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveProductBundleStats(siteID: self.sampleSiteID,
                                                                  unit: .daily,
                                                                  timeZone: .current,
                                                                  earliestDateToInclude: Date(),
                                                                  latestDateToInclude: Date(),
                                                                  quantity: 2,
                                                                  forceRefresh: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let bundleStats = try XCTUnwrap(result.get())
        assertEqual(sampleBundleStats(), bundleStats)
    }

    /// Verifies that `StatsActionV4.retrieveProductBundleStats` returns an error whenever there is an error response from the backend.
    ///
    func test_retrieveProductBundleStats_returns_error_upon_reponse_error() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "reports/bundles/stats", filename: "generic_error")

        // When
        let result: Result<ProductBundleStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveProductBundleStats(siteID: self.sampleSiteID,
                                                                  unit: .daily,
                                                                  timeZone: .current,
                                                                  earliestDateToInclude: Date(),
                                                                  latestDateToInclude: Date(),
                                                                  quantity: 2,
                                                                  forceRefresh: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `StatsActionV4.retrieveProductBundleStats` returns an error whenever there is no backend response.
    ///
    func test_retrieveProductBundleStats_returns_error_upon_empty_response() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<ProductBundleStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveProductBundleStats(siteID: self.sampleSiteID,
                                                                  unit: .daily,
                                                                  timeZone: .current,
                                                                  earliestDateToInclude: Date(),
                                                                  latestDateToInclude: Date(),
                                                                  quantity: 2,
                                                                  forceRefresh: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    // MARK: - StatsStoreV4.retrieveTopProductBundles

    /// Verifies that `StatsActionV4.retrieveTopProductBundles` returns the retrieved product bundle report items.
    ///
    func test_retrieveTopProductBundles_returns_retrieved_product_bundles() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "reports/bundles", filename: "product-bundle-top-bundles")

        // When
        let result: Result<[ProductsReportItem], Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveTopProductBundles(siteID: self.sampleSiteID,
                                                                 timeZone: .current,
                                                                 earliestDateToInclude: Date(),
                                                                 latestDateToInclude: Date(),
                                                                 quantity: 5) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let topBundles = try XCTUnwrap(result.get())
        assertEqual(5, topBundles.count)
        assertEqual(sampleTopBundle(), topBundles.first)
    }

    /// Verifies that `StatsActionV4.retrieveTopProductBundles` returns an error whenever there is an error response from the backend.
    ///
    func test_retrieveTopProductBundles_returns_error_upon_reponse_error() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "reports/bundles", filename: "generic_error")

        // When
        let result: Result<[ProductsReportItem], Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveTopProductBundles(siteID: self.sampleSiteID,
                                                                 timeZone: .current,
                                                                 earliestDateToInclude: Date(),
                                                                 latestDateToInclude: Date(),
                                                                 quantity: 5) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `StatsActionV4.retrieveTopProductBundles` returns an error whenever there is no backend response.
    ///
    func test_retrieveTopProductBundles_returns_error_upon_empty_response() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<[ProductsReportItem], Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveTopProductBundles(siteID: self.sampleSiteID,
                                                                 timeZone: .current,
                                                                 earliestDateToInclude: Date(),
                                                                 latestDateToInclude: Date(),
                                                                 quantity: 5) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    // MARK: - StatsStoreV4.retrieveUsedGiftCardStats

    /// Verifies that `StatsActionV4.retrieveUsedGiftCardStats` returns the retrieved bundle stats.
    ///
    func test_retrieveUsedGiftCardStats_returns_retrieved_stats() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "reports/giftcards/used/stats", filename: "gift-card-stats")

        // When
        let result: Result<GiftCardStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveUsedGiftCardStats(siteID: self.sampleSiteID,
                                                                 unit: .daily,
                                                                 timeZone: .current,
                                                                 earliestDateToInclude: Date(),
                                                                 latestDateToInclude: Date(),
                                                                 quantity: 2,
                                                                 forceRefresh: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isSuccess)
        let giftCardStats = try XCTUnwrap(result.get())
        assertEqual(sampleGiftCardStats(), giftCardStats)
    }

    /// Verifies that `StatsActionV4.retrieveUsedGiftCardStats` returns an error whenever there is an error response from the backend.
    ///
    func test_retrieveUsedGiftCardStats_returns_error_upon_reponse_error() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)
        network.simulateResponse(requestUrlSuffix: "reports/giftcards/used/stats", filename: "generic_error")

        // When
        let result: Result<GiftCardStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveUsedGiftCardStats(siteID: self.sampleSiteID,
                                                                 unit: .daily,
                                                                 timeZone: .current,
                                                                 earliestDateToInclude: Date(),
                                                                 latestDateToInclude: Date(),
                                                                 quantity: 2,
                                                                 forceRefresh: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }

    /// Verifies that `StatsActionV4.retrieveUsedGiftCardStats` returns an error whenever there is no backend response.
    ///
    func test_retrieveUsedGiftCardStats_returns_error_upon_empty_response() throws {
        // Given
        let store = StatsStoreV4(dispatcher: dispatcher, storageManager: storageManager, network: network)

        // When
        let result: Result<GiftCardStats, Error> = try waitForStats { promise in
            let action = StatsActionV4.retrieveUsedGiftCardStats(siteID: self.sampleSiteID,
                                                                 unit: .daily,
                                                                 timeZone: .current,
                                                                 earliestDateToInclude: Date(),
                                                                 latestDateToInclude: Date(),
                                                                 quantity: 2,
                                                                 forceRefresh: false) { result in
                promise(result)
            }
            store.onAction(action)
        }

        // Then
        XCTAssertTrue(result.isFailure)
    }
}


// MARK: - Private Methods
//
private extension StatsStoreV4Tests {
    /// Keeps the completion transferable without changing the synchronous test setup.
    func waitForStats<Value: Sendable>(file: StaticString = #filePath,
                                       line: UInt = #line,
                                       timeout: TimeInterval = 5.0,
                                       awaiting: (_ promise: @escaping @Sendable (Value) -> Void) throws -> Void) throws -> Value {
        let completion = expectation(description: "Expect stats completion to be called.")
        let receivedValue = Mutex<Value?>(nil)

        try awaiting { value in
            receivedValue.withLock { $0 = value }
            completion.fulfill()
        }

        if XCTWaiter.wait(for: [completion], timeout: timeout) == .timedOut {
            XCTFail("Timed out waiting for stats completion.", file: file, line: line)
        }

        return try receivedValue.withLock { try XCTUnwrap($0, file: file, line: line) }
    }

    // MARK: - Order Stats V4 Sample

    func sampleStats() -> Networking.OrderStatsV4 {
        return OrderStatsV4(siteID: sampleSiteID,
                            granularity: .monthly,
                            totals: sampleTotals(),
                            intervals: sampleIntervals())
    }


    /// Matches `totals` field in `order-stats-v4-year` response.
    func sampleTotals() -> Networking.OrderStatsV4Totals {
        return OrderStatsV4Totals(totalOrders: 3,
                                  totalItemsSold: 5,
                                  grossRevenue: 800,
                                  grossSales: 0,
                                  netRevenue: 800,
                                  averageOrderValue: 266)
    }

    /// Matches the first interval's `subtotals` field in `order-stats-v4-year` response.
    func sampleIntervalSubtotals() -> Networking.OrderStatsV4Totals {
        return OrderStatsV4Totals(totalOrders: 3,
                                  totalItemsSold: 5,
                                  grossRevenue: 800,
                                  grossSales: 0,
                                  netRevenue: 800,
                                  averageOrderValue: 266)
    }

    func sampleIntervals() -> [Networking.OrderStatsV4Interval] {
        return [sampleIntervalMonthly()]
    }

    func sampleIntervalMonthly() -> Networking.OrderStatsV4Interval {
        return OrderStatsV4Interval(interval: "2019",
                                    dateStart: "2019-07-09 00:00:00",
                                    dateEnd: "2019-07-09 23:59:59",
                                    subtotals: sampleIntervalSubtotals())
    }

    func sampleStatsMutated() -> Networking.OrderStatsV4 {
        return OrderStatsV4(siteID: sampleSiteID,
                            granularity: .yearly,
                            totals: sampleTotalsMutated(),
                            intervals: sampleIntervalsMutated())
    }

    func sampleIntervalsMutated() -> [Networking.OrderStatsV4Interval] {
        return [sampleIntervalYearMutated()]
    }

    func sampleIntervalYearMutated() -> Networking.OrderStatsV4Interval {
        return OrderStatsV4Interval(interval: "2019",
                                    dateStart: "2019-07-09 00:00:00",
                                    dateEnd: "2019-07-09 23:59:59",
                                    subtotals: sampleTotalsMutated())
    }

    func sampleTotalsMutated() -> Networking.OrderStatsV4Totals {
        return OrderStatsV4Totals(totalOrders: 10,
                                  totalItemsSold: 0,
                                  grossRevenue: 0,
                                  grossSales: 0,
                                  netRevenue: 0,
                                  averageOrderValue: 0)
    }

    // MARK: - Site Visit Stats Sample

    func sampleSiteVisitStats() -> Networking.SiteVisitStats {
        return SiteVisitStats(siteID: sampleSiteID,
                              date: "2015-08-06",
                              granularity: .year,
                              items: [sampleSiteVisitStatsItem1(), sampleSiteVisitStatsItem2()])
    }


    func sampleSiteVisitStatsItem1() -> Networking.SiteVisitStatsItem {
        return SiteVisitStatsItem(period: "2014-01-01", visitors: 1135, views: 12821)
    }

    func sampleSiteVisitStatsItem2() -> Networking.SiteVisitStatsItem {
        return SiteVisitStatsItem(period: "2015-01-01", visitors: 1629, views: 14808)
    }

    func sampleSiteVisitStatsMutated() -> Networking.SiteVisitStats {
        return SiteVisitStats(siteID: sampleSiteID,
                              date: "2015-08-06",
                              granularity: .year,
                              items: [sampleSiteVisitStatsItem1Mutated(), sampleSiteVisitStatsItem2Mutated()])
    }


    func sampleSiteVisitStatsItem1Mutated() -> Networking.SiteVisitStatsItem {
        return SiteVisitStatsItem(period: "2014-01-01", visitors: 1140, views: 12831)
    }

    func sampleSiteVisitStatsItem2Mutated() -> Networking.SiteVisitStatsItem {
        return SiteVisitStatsItem(period: "2015-01-01", visitors: 1634, views: 14818)
    }

    // MARK: - Top Earner Stats Sample

    func sampleTopEarnerStats() -> Networking.TopEarnerStats {
        return TopEarnerStats(siteID: sampleSiteID,
                              date: "2020",
                              granularity: .year,
                              limit: "2",
                              items: [sampleTopEarnerStatsItem1(), sampleTopEarnerStatsItem2()])
    }

    func sampleTopEarnerStatsItem1() -> Networking.TopEarnerStatsItem {
        return TopEarnerStatsItem(productID: 233,
                                  productName: "Colorful Sunglasses Subscription",
                                  quantity: 5,
                                  total: 177,
                                  currency: "",
                                  imageUrl: "https://example.com/wp-content/uploads/2023/01/sunglasses-2-600x600.jpg")
    }

    func sampleTopEarnerStatsItem2() -> Networking.TopEarnerStatsItem {
        return TopEarnerStatsItem(productID: 27,
                                  productName: "Album",
                                  quantity: 1,
                                  total: 0,
                                  currency: "",
                                  imageUrl: "https://example.com/wp-content/uploads/2023/01/album-1-600x600.jpg")
    }

    func sampleTopEarnerStatsMutated() -> Networking.TopEarnerStats {
        return TopEarnerStats(siteID: sampleSiteID,
                              date: "2020",
                              granularity: .year,
                              limit: "2",
                              items: [sampleTopEarnerStatsMutatedItem1(), sampleTopEarnerStatsMutatedItem2()])
    }

    func sampleTopEarnerStatsMutatedItem1() -> Networking.TopEarnerStatsItem {
        return TopEarnerStatsItem(productID: 233,
                                  productName: "Colorful Sunglasses Subscription",
                                  quantity: 8,
                                  total: 215,
                                  currency: "",
                                  imageUrl: "https://example.com/wp-content/uploads/2023/01/sunglasses-2-600x600.jpg")
    }

    func sampleTopEarnerStatsMutatedItem2() -> Networking.TopEarnerStatsItem {
        return TopEarnerStatsItem(productID: 27,
                                  productName: "Album",
                                  quantity: 4,
                                  total: 45,
                                  currency: "",
                                  imageUrl: "https://example.com/wp-content/uploads/2023/01/album-1-600x600.jpg")
    }

    // MARK: - Site Summary Stats Sample

    func sampleSiteSummaryStats() -> Networking.SiteSummaryStats {
        return SiteSummaryStats(siteID: sampleSiteID,
                                date: "2022-12-09",
                                period: .day,
                                visitors: 12,
                                views: 123)
    }

    func sampleSiteSummaryStatsMutated() -> Networking.SiteSummaryStats {
        return SiteSummaryStats(siteID: sampleSiteID,
                                date: "2022-12-09",
                                period: .day,
                                visitors: 15,
                                views: 127)
    }

    func sampleSiteSummaryStatsQuarter() -> Networking.SiteSummaryStats {
        return SiteSummaryStats(siteID: sampleSiteID,
                                date: "2022-12-09",
                                period: .month,
                                visitors: 243,
                                views: 486)
    }

    // MARK: - Product Bundle Stats Sample

    func sampleBundleStats() -> Networking.ProductBundleStats {
        ProductBundleStats(siteID: sampleSiteID,
                           granularity: .daily,
                           totals: sampleBundleStatsTotals(),
                           intervals: [sampleBundleStatsInterval1(), sampleBundleStatsInterval2()])
    }

    func sampleBundleStatsTotals() -> Networking.ProductBundleStatsTotals {
        ProductBundleStatsTotals(totalItemsSold: 5,
                                 totalBundledItemsSold: 3,
                                 netRevenue: 50,
                                 totalOrders: 2,
                                 totalProducts: 4)
    }

    func sampleBundleStatsInterval1() -> Networking.ProductBundleStatsInterval {
        ProductBundleStatsInterval(interval: "2024-01-21",
                                   dateStart: "2024-01-21 00:00:00",
                                   dateEnd: "2024-01-21 23:59:59",
                                   subtotals: .init(totalItemsSold: 3,
                                                    totalBundledItemsSold: 2,
                                                    netRevenue: 35,
                                                    totalOrders: 1,
                                                    totalProducts: 2))
    }

    func sampleBundleStatsInterval2() -> Networking.ProductBundleStatsInterval {
        ProductBundleStatsInterval(interval: "2024-01-20",
                                   dateStart: "2024-01-20 00:00:00",
                                   dateEnd: "2024-01-20 23:59:59",
                                   subtotals: .init(totalItemsSold: 2,
                                                    totalBundledItemsSold: 1,
                                                    netRevenue: 15,
                                                    totalOrders: 1,
                                                    totalProducts: 2))
    }

    // MARK: - Top Product Bundles Sample

    func sampleTopBundle() -> Networking.ProductsReportItem {
        ProductsReportItem(productID: 507,
                            productName: "Awesome bundle",
                            quantity: 6,
                            total: 361,
                            imageUrl: "https://example.com/wp-content/uploads/2023/01/logo-1-600x599.jpg")
    }

    // MARK: - Gift Card Stats Sample

    func sampleGiftCardStats() -> Networking.GiftCardStats {
        GiftCardStats(siteID: sampleSiteID,
                      granularity: .daily,
                      totals: sampleGiftCardStatsTotals(),
                      intervals: [sampleGiftCardStatsInterval()])
    }

    func sampleGiftCardStatsTotals() -> Networking.GiftCardStatsTotals {
        GiftCardStatsTotals(giftCardsCount: 1,
                            usedAmount: 20,
                            refundedAmount: 0,
                            netAmount: 20)
    }

    func sampleGiftCardStatsInterval() -> Networking.GiftCardStatsInterval {
        GiftCardStatsInterval(interval: "2024-02",
                                   dateStart: "2024-01-08 00:00:00",
                                   dateEnd: "2024-01-14 23:59:59",
                                   subtotals: sampleGiftCardStatsTotals())
    }
}
