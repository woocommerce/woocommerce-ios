import Foundation
import Testing
@testable import Networking

struct BackgroundCatalogDownloadCoordinatorTests {
    private let pendingFileStore: PendingCatalogFileStore
    private let downloadStateStore: BackgroundDownloadStateStore
    private let fileManager: FileManager

    init() {
        let testDefaults = UserDefaults(suiteName: "BackgroundCatalogDownloadCoordinatorTests.\(UUID().uuidString)")!
        pendingFileStore = PendingCatalogFileStore(userDefaults: testDefaults)
        downloadStateStore = BackgroundDownloadStateStore(userDefaults: testDefaults)
        fileManager = .default
    }

    @Test func handleBackgroundSessionEvent_loads_saved_state() async {
        // Given
        let sessionIdentifier = "com.woocommerce.pos.catalog.download.123"
        let siteID: Int64 = 456
        let state = BackgroundDownloadState(
            sessionIdentifier: sessionIdentifier,
            siteID: siteID,
            downloadStartedAt: Date(timeIntervalSince1970: 1_000)
        )
        downloadStateStore.save(state)

        let mockDownloader = MockBackgroundDownloader()
        mockDownloader.mockFileURL = URL(fileURLWithPath: "/tmp/test.json")
        let coordinator = makeCoordinator(downloader: mockDownloader)

        var parsedSiteID: Int64?
        var parsedFileURL: URL?

        // When
        await coordinator.handleBackgroundSessionEvent(
            sessionIdentifier: sessionIdentifier,
            completionHandler: { },
            parseHandler: { fileURL, siteID, _ in
                parsedFileURL = fileURL
                parsedSiteID = siteID
            }
        )

        // Then
        #expect(parsedSiteID == siteID)
        #expect(parsedFileURL?.path == "/tmp/test.json")
    }

    @Test func handleBackgroundSessionEvent_passes_download_start_date_to_parse_handler() async {
        // Given
        let sessionIdentifier = "com.woocommerce.pos.catalog.download.snapshot-date"
        let downloadStartedAt = Date(timeIntervalSince1970: 1_000)
        downloadStateStore.save(.init(sessionIdentifier: sessionIdentifier,
                                      siteID: 456,
                                      downloadStartedAt: downloadStartedAt))

        let mockDownloader = MockBackgroundDownloader()
        mockDownloader.mockFileURL = URL(fileURLWithPath: "/tmp/test.json")
        let coordinator = makeCoordinator(downloader: mockDownloader)

        var parsedSnapshotDate: Date?

        // When
        await coordinator.handleBackgroundSessionEvent(
            sessionIdentifier: sessionIdentifier,
            completionHandler: { },
            parseHandler: { _, _, snapshotDate in
                parsedSnapshotDate = snapshotDate
            }
        )

        // Then — the parse handler receives when the download started, not the current time,
        // so the persisted sync watermark reflects the snapshot's real age
        #expect(parsedSnapshotDate == downloadStartedAt)
    }

    @Test func handleBackgroundSessionEvent_calls_completion_handler_when_no_state() async {
        // Given
        let sessionIdentifier = "com.woocommerce.pos.catalog.download.999"
        let mockDownloader = MockBackgroundDownloader()
        let coordinator = makeCoordinator(downloader: mockDownloader)

        var parseCalled = false

        // When
        await confirmation("Completion handler called") { completionCalled in
            await coordinator.handleBackgroundSessionEvent(
                sessionIdentifier: sessionIdentifier,
                completionHandler: {
                    completionCalled()
                },
                parseHandler: { _, _, _ in
                    parseCalled = true
                }
            )
        }

        // Then
        #expect(parseCalled == false) // Should not parse without state
    }

    @Test func handleBackgroundSessionEvent_clears_state_after_processing() async {
        // Given
        let sessionIdentifier = "com.woocommerce.pos.catalog.download.789"
        let state = BackgroundDownloadState(
            sessionIdentifier: sessionIdentifier,
            siteID: 111,
            downloadStartedAt: Date(timeIntervalSince1970: 1_000)
        )
        downloadStateStore.save(state)

        let mockDownloader = MockBackgroundDownloader()
        mockDownloader.mockFileURL = URL(fileURLWithPath: "/tmp/test.json")
        let coordinator = makeCoordinator(downloader: mockDownloader)

        // When
        await coordinator.handleBackgroundSessionEvent(
            sessionIdentifier: sessionIdentifier,
            completionHandler: { },
            parseHandler: { _, _, _ in }
        )

        // Then - state should be cleared
        let loadedState = downloadStateStore.load(for: sessionIdentifier)
        #expect(loadedState == nil)
    }

    @Test func handleBackgroundSessionEvent_reconnects_to_session() async {
        // Given
        let sessionIdentifier = "com.woocommerce.pos.catalog.download.reconnect"
        let state = BackgroundDownloadState(
            sessionIdentifier: sessionIdentifier,
            siteID: 222,
            downloadStartedAt: Date(timeIntervalSince1970: 1_000)
        )
        downloadStateStore.save(state)

        let mockDownloader = MockBackgroundDownloader()
        mockDownloader.mockFileURL = URL(fileURLWithPath: "/tmp/catalog.json")
        let coordinator = makeCoordinator(downloader: mockDownloader)

        // When
        await coordinator.handleBackgroundSessionEvent(
            sessionIdentifier: sessionIdentifier,
            completionHandler: { },
            parseHandler: { _, _, _ in }
        )

        // Then
        #expect(mockDownloader.reconnectSessionCallCount == 1)
        #expect(mockDownloader.lastReconnectSessionIdentifier == sessionIdentifier)
    }

    @Test func handleBackgroundSessionEvent_when_parse_succeeds_then_clears_all_state_and_deletes_file() async throws {
        // Given
        let sessionIdentifier = "com.woocommerce.pos.catalog.download.ok"
        let siteID: Int64 = 111
        downloadStateStore.save(.init(sessionIdentifier: sessionIdentifier,
                                      siteID: siteID,
                                      downloadStartedAt: Date(timeIntervalSince1970: 1_000)))

        let downloadedFile = try makeDownloadedFile(named: "catalog.json")
        let mockDownloader = MockBackgroundDownloader()
        mockDownloader.mockFileURL = downloadedFile
        let coordinator = makeCoordinator(downloader: mockDownloader)

        var stagedPath: String?

        // When
        await coordinator.handleBackgroundSessionEvent(
            sessionIdentifier: sessionIdentifier,
            completionHandler: { },
            parseHandler: { url, _, _ in
                stagedPath = url.path
            }
        )

        // Then
        #expect(downloadStateStore.load(for: sessionIdentifier) == nil)
        #expect(pendingFileStore.load() == nil)
        if let stagedPath {
            #expect(fileManager.fileExists(atPath: stagedPath) == false)
        }
    }

    @Test func handleBackgroundSessionEvent_when_parse_throws_then_leaves_staged_file_and_pending_record() async throws {
        // Given
        let sessionIdentifier = "com.woocommerce.pos.catalog.download.fail"
        let siteID: Int64 = 222
        let downloadStartedAt = Date(timeIntervalSince1970: 1_000)
        downloadStateStore.save(.init(sessionIdentifier: sessionIdentifier,
                                      siteID: siteID,
                                      downloadStartedAt: downloadStartedAt))

        let downloadedFile = try makeDownloadedFile(named: "catalog.json")
        let mockDownloader = MockBackgroundDownloader()
        mockDownloader.mockFileURL = downloadedFile
        let coordinator = makeCoordinator(downloader: mockDownloader)

        struct ParseError: Error {}
        var stagedPath: String?

        // When
        await coordinator.handleBackgroundSessionEvent(
            sessionIdentifier: sessionIdentifier,
            completionHandler: { },
            parseHandler: { url, _, _ in
                stagedPath = url.path
                throw ParseError()
            }
        )

        // Then
        #expect(downloadStateStore.load(for: sessionIdentifier) == nil) // session state always cleared
        let pending = try #require(pendingFileStore.load())
        #expect(pending.siteID == siteID)
        #expect(pending.createdAt == downloadStartedAt)
        let staged = try #require(stagedPath)
        #expect(pending.filePath == staged)
        #expect(fileManager.fileExists(atPath: staged) == true)

        // Cleanup
        try? fileManager.removeItem(atPath: staged)
    }

    @Test func resumePendingParseIfNeeded_when_no_pending_record_then_does_nothing() async {
        // Given
        pendingFileStore.clear()
        let coordinator = makeCoordinator(downloader: MockBackgroundDownloader())

        var parseCalled = false

        // When
        await coordinator.resumePendingParseIfNeeded { _, _, _ in
            parseCalled = true
        }

        // Then
        #expect(parseCalled == false)
    }

    @Test func resumePendingParseIfNeeded_when_pending_record_but_file_missing_then_clears_record() async {
        // Given
        pendingFileStore.save(.init(filePath: "/does/not/exist/catalog.json",
                                    siteID: 333,
                                    createdAt: Date(timeIntervalSince1970: 1_000)))
        let coordinator = makeCoordinator(downloader: MockBackgroundDownloader())

        var parseCalled = false

        // When
        await coordinator.resumePendingParseIfNeeded { _, _, _ in
            parseCalled = true
        }

        // Then
        #expect(parseCalled == false)
        #expect(pendingFileStore.load() == nil)
    }

    @Test func resumePendingParseIfNeeded_when_file_exists_and_parse_succeeds_then_deletes_file_and_clears_record() async throws {
        // Given
        let downloadedFile = try makeStagedFile(named: "pending.json")
        pendingFileStore.save(.init(filePath: downloadedFile.path,
                                    siteID: 444,
                                    createdAt: Date(timeIntervalSince1970: 1_000)))
        let coordinator = makeCoordinator(downloader: MockBackgroundDownloader())

        var parsedSiteID: Int64?

        // When
        await coordinator.resumePendingParseIfNeeded { url, siteID, _ in
            #expect(url.path == downloadedFile.path)
            parsedSiteID = siteID
        }

        // Then
        #expect(parsedSiteID == 444)
        #expect(pendingFileStore.load() == nil)
        #expect(fileManager.fileExists(atPath: downloadedFile.path) == false)
    }

    @Test func resumePendingParseIfNeeded_when_parse_throws_then_leaves_file_for_next_retry() async throws {
        // Given
        let downloadedFile = try makeStagedFile(named: "pending.json")
        pendingFileStore.save(.init(filePath: downloadedFile.path,
                                    siteID: 555,
                                    createdAt: Date(timeIntervalSince1970: 1_000)))
        let coordinator = makeCoordinator(downloader: MockBackgroundDownloader())

        struct ParseError: Error {}

        // When
        await coordinator.resumePendingParseIfNeeded { _, _, _ in
            throw ParseError()
        }

        // Then
        let pending = try #require(pendingFileStore.load())
        #expect(pending.filePath == downloadedFile.path)
        #expect(fileManager.fileExists(atPath: downloadedFile.path) == true)

        // Cleanup
        try? fileManager.removeItem(at: downloadedFile)
    }

    @Test func handleBackgroundSessionEvent_when_old_pending_file_exists_and_new_file_stages_then_replaces_pending_record() async throws {
        // Given — an orphaned pending file from a prior session
        let oldStagedFile = try makeStagedFile(named: "old-staged.json")
        pendingFileStore.save(.init(filePath: oldStagedFile.path,
                                    siteID: 888,
                                    createdAt: Date(timeIntervalSince1970: 1_000)))

        // ...and a fresh wake event
        let sessionIdentifier = "com.woocommerce.pos.catalog.download.supersede"
        let newSiteID: Int64 = 999
        downloadStateStore.save(.init(sessionIdentifier: sessionIdentifier,
                                      siteID: newSiteID,
                                      downloadStartedAt: Date(timeIntervalSince1970: 1_000)))

        let newDownloadedFile = try makeDownloadedFile(named: "new-download.json")
        let mockDownloader = MockBackgroundDownloader()
        mockDownloader.mockFileURL = newDownloadedFile
        let coordinator = makeCoordinator(downloader: mockDownloader)

        // When
        await coordinator.handleBackgroundSessionEvent(
            sessionIdentifier: sessionIdentifier,
            completionHandler: { },
            parseHandler: { _, _, _ in }
        )

        // Then — old staged file gone, new flow completed normally
        #expect(fileManager.fileExists(atPath: oldStagedFile.path) == false)
        #expect(downloadStateStore.load(for: sessionIdentifier) == nil)
    }

    @Test func handleBackgroundSessionEvent_when_staging_new_file_fails_then_keeps_existing_pending_record() async throws {
        // Given — a recoverable pending file from a prior session
        let oldStagedFile = try makeStagedFile(named: "old-staged.json")
        pendingFileStore.save(.init(filePath: oldStagedFile.path,
                                    siteID: 888,
                                    createdAt: Date(timeIntervalSince1970: 1_000)))

        let sessionIdentifier = "com.woocommerce.pos.catalog.download.stage-fails"
        downloadStateStore.save(.init(sessionIdentifier: sessionIdentifier,
                                      siteID: 999,
                                      downloadStartedAt: Date(timeIntervalSince1970: 1_000)))

        let mockDownloader = MockBackgroundDownloader()
        mockDownloader.mockFileURL = URL(fileURLWithPath: "/tmp/missing-new-download-\(UUID().uuidString).json")
        let coordinator = makeCoordinator(downloader: mockDownloader)

        // When
        await coordinator.handleBackgroundSessionEvent(
            sessionIdentifier: sessionIdentifier,
            completionHandler: { },
            parseHandler: { _, _, _ in }
        )

        // Then — the old pending file remains recoverable because no durable replacement exists
        let pending = try #require(pendingFileStore.load())
        #expect(pending.filePath == oldStagedFile.path)
        #expect(fileManager.fileExists(atPath: oldStagedFile.path) == true)

        // Cleanup
        try? fileManager.removeItem(at: oldStagedFile)
    }

    @Test func resumePendingParseIfNeeded_passes_created_at_to_parse_handler() async throws {
        // Given — a pending file staged at a known moment in the past
        let stagedFile = try makeStagedFile(named: "pending.json")
        let createdAt = Date(timeIntervalSince1970: 1_000)
        pendingFileStore.save(.init(filePath: stagedFile.path, siteID: 444, createdAt: createdAt))
        let coordinator = makeCoordinator(downloader: MockBackgroundDownloader())

        var parsedSnapshotDate: Date?

        // When
        await coordinator.resumePendingParseIfNeeded { _, _, snapshotDate in
            parsedSnapshotDate = snapshotDate
        }

        // Then — the parse handler receives the snapshot's own staging date, not the current
        // time, so the persisted sync watermark reflects the data's real age and the next
        // incremental sync refetches everything modified since then
        #expect(parsedSnapshotDate == createdAt)
        #expect(pendingFileStore.load() == nil)
    }

    // MARK: - discardPendingParse

    @Test func discardPendingParse_when_pending_record_matches_site_then_deletes_file_and_clears_record() async throws {
        // Given
        let stagedFile = try makeStagedFile(named: "superseded.json")
        pendingFileStore.save(.init(filePath: stagedFile.path,
                                    siteID: 444,
                                    createdAt: Date(timeIntervalSince1970: 1_000)))
        let coordinator = makeCoordinator(downloader: MockBackgroundDownloader())

        // When — a full sync for the same site persisted successfully
        coordinator.discardPendingParse(for: 444)

        // Then — the staged snapshot is superseded, so it is removed
        #expect(pendingFileStore.load() == nil)
        #expect(fileManager.fileExists(atPath: stagedFile.path) == false)
    }

    @Test func discardPendingParse_when_pending_record_is_for_other_site_then_keeps_it() async throws {
        // Given
        let stagedFile = try makeStagedFile(named: "other-site.json")
        pendingFileStore.save(.init(filePath: stagedFile.path,
                                    siteID: 444,
                                    createdAt: Date(timeIntervalSince1970: 1_000)))
        let coordinator = makeCoordinator(downloader: MockBackgroundDownloader())

        // When — a full sync for a different site persisted
        coordinator.discardPendingParse(for: 555)

        // Then — the other site's pending retry is still valid, so it is untouched
        let pending = pendingFileStore.load()
        #expect(pending?.siteID == 444)
        #expect(fileManager.fileExists(atPath: stagedFile.path) == true)

        // Cleanup
        try? fileManager.removeItem(at: stagedFile)
    }

    @Test func discardPendingParse_when_no_pending_record_then_does_nothing() async {
        // Given
        pendingFileStore.clear()
        let coordinator = makeCoordinator(downloader: MockBackgroundDownloader())

        // When
        coordinator.discardPendingParse(for: 444)

        // Then
        #expect(pendingFileStore.load() == nil)
    }

    // MARK: - Folder checks before deleting

    @Test func test_resumePendingParseIfNeeded_when_record_points_outside_staging_folder_then_clears_record_without_parsing_or_deleting() async throws {
        // Given
        let outsideFile = try makeDownloadedFile(named: "outside.json")
        defer { try? fileManager.removeItem(at: outsideFile) }
        pendingFileStore.save(.init(filePath: outsideFile.path,
                                    siteID: 444,
                                    createdAt: Date(timeIntervalSince1970: 1_000)))
        let coordinator = makeCoordinator(downloader: MockBackgroundDownloader())

        var parseCalled = false

        // When
        await coordinator.resumePendingParseIfNeeded { _, _, _ in
            parseCalled = true
        }

        // Then
        #expect(parseCalled == false)
        #expect(pendingFileStore.load() == nil)
        #expect(fileManager.fileExists(atPath: outsideFile.path) == true)
    }

    @Test func test_discardPendingParse_when_record_points_outside_staging_folder_then_clears_record_without_deleting() async throws {
        // Given
        let outsideFile = try makeDownloadedFile(named: "outside.json")
        defer { try? fileManager.removeItem(at: outsideFile) }
        pendingFileStore.save(.init(filePath: outsideFile.path,
                                    siteID: 444,
                                    createdAt: Date(timeIntervalSince1970: 1_000)))
        let coordinator = makeCoordinator(downloader: MockBackgroundDownloader())

        // When
        coordinator.discardPendingParse(for: 444)

        // Then
        #expect(pendingFileStore.load() == nil)
        #expect(fileManager.fileExists(atPath: outsideFile.path) == true)
    }

    @Test func test_handleBackgroundSessionEvent_when_superseded_record_points_outside_staging_folder_then_does_not_delete_it() async throws {
        // Given
        let outsideFile = try makeDownloadedFile(named: "outside.json")
        defer { try? fileManager.removeItem(at: outsideFile) }
        pendingFileStore.save(.init(filePath: outsideFile.path,
                                    siteID: 888,
                                    createdAt: Date(timeIntervalSince1970: 1_000)))

        let sessionIdentifier = "com.woocommerce.pos.catalog.download.outside-superseded"
        downloadStateStore.save(.init(sessionIdentifier: sessionIdentifier,
                                      siteID: 999,
                                      downloadStartedAt: Date(timeIntervalSince1970: 1_000)))
        let mockDownloader = MockBackgroundDownloader()
        mockDownloader.mockFileURL = try makeDownloadedFile(named: "new-download.json")
        let coordinator = makeCoordinator(downloader: mockDownloader)

        // When
        await coordinator.handleBackgroundSessionEvent(
            sessionIdentifier: sessionIdentifier,
            completionHandler: { },
            parseHandler: { _, _, _ in }
        )

        // Then
        #expect(fileManager.fileExists(atPath: outsideFile.path) == true)
    }

    @Test(arguments: [true, false])
    func test_handleBackgroundSessionEvent_when_staging_fails_then_removes_temporary_download_after_parse(parseSucceeds: Bool) async throws {
        // Given
        let sessionIdentifier = "com.woocommerce.pos.catalog.download.stage-fails-cleanup"
        downloadStateStore.save(.init(sessionIdentifier: sessionIdentifier,
                                      siteID: 999,
                                      downloadStartedAt: Date(timeIntervalSince1970: 1_000)))
        let downloadedFile = try makeDownloadedFile(named: "download.json")
        defer { try? fileManager.removeItem(at: downloadedFile) }
        let mockDownloader = MockBackgroundDownloader()
        mockDownloader.mockFileURL = downloadedFile
        let coordinator = BackgroundCatalogDownloadCoordinator(backgroundDownloader: mockDownloader,
                                                               fileManager: MoveFailingFileManager(),
                                                               pendingCatalogFileStore: pendingFileStore,
                                                               backgroundDownloadStateStore: downloadStateStore)
        struct ParseError: Error {}
        var parsedURL: URL?

        // When
        await coordinator.handleBackgroundSessionEvent(
            sessionIdentifier: sessionIdentifier,
            completionHandler: { },
            parseHandler: { url, _, _ in
                parsedURL = url
                if !parseSucceeds {
                    throw ParseError()
                }
            }
        )

        // Then
        #expect(parsedURL == downloadedFile)
        #expect(fileManager.fileExists(atPath: downloadedFile.path) == false)
        #expect(pendingFileStore.load() == nil)
    }

    // MARK: - PendingCatalogFile round-trips

    @Suite
    struct PendingCatalogFileStorage {
        private let store: PendingCatalogFileStore

        init() {
            let testDefaults = UserDefaults(suiteName: "PendingCatalogFileStorage.\(UUID().uuidString)")!
            store = PendingCatalogFileStore(userDefaults: testDefaults)
        }

        @Test func save_then_load_round_trips_the_value() {
            // Given
            let pending = PendingCatalogFile(filePath: "/tmp/catalog.json",
                                             siteID: 42,
                                             createdAt: Date(timeIntervalSince1970: 1_000))

            // When
            store.save(pending)
            let loaded = store.load()

            // Then
            #expect(loaded?.filePath == "/tmp/catalog.json")
            #expect(loaded?.siteID == 42)
        }

        @Test func clear_removes_the_stored_value() {
            // Given
            store.save(.init(filePath: "/tmp/x",
                             siteID: 1,
                             createdAt: Date(timeIntervalSince1970: 1_000)))

            // When
            store.clear()

            // Then
            #expect(store.load() == nil)
        }

        @Test func load_returns_nil_when_nothing_stored() {
            // Given fresh isolated suite
            // Then
            #expect(store.load() == nil)
        }

        @Test func save_then_load_round_trips_created_at() {
            // Given
            let createdAt = Date(timeIntervalSince1970: 12_345)

            // When
            store.save(.init(filePath: "/tmp/catalog.json", siteID: 7, createdAt: createdAt))

            // Then
            #expect(store.load()?.createdAt == createdAt)
        }

        @Test func decoding_legacy_record_without_createdAt_defaults_to_distantPast() throws {
            // Given — a record written before `createdAt` existed
            let legacyJSON = Data(#"{"filePath":"/tmp/legacy.json","siteID":9}"#.utf8)

            // When
            let decoded = try JSONDecoder().decode(PendingCatalogFile.self, from: legacyJSON)

            // Then — treated as maximally stale so it is discarded rather than re-applied
            #expect(decoded.filePath == "/tmp/legacy.json")
            #expect(decoded.siteID == 9)
            #expect(decoded.createdAt == .distantPast)
        }
    }

    // MARK: - Helpers

    private func makeCoordinator(downloader: BackgroundDownloadProtocol) -> BackgroundCatalogDownloadCoordinator {
        BackgroundCatalogDownloadCoordinator(
            backgroundDownloader: downloader,
            pendingCatalogFileStore: pendingFileStore,
            backgroundDownloadStateStore: downloadStateStore
        )
    }

    /// Writes a file into the coordinator's staging folder, `Caches/POSPendingCatalog`,
    /// where pending records are expected to point.
    private func makeStagedFile(named name: String) throws -> URL {
        let directory = try fileManager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("POSPendingCatalog", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("test-\(UUID().uuidString)-\(name)")
        try Data("{}".utf8).write(to: file)
        return file
    }

    private func makeDownloadedFile(named name: String) throws -> URL {
        // Simulate iOS's ephemeral temp download location — outside Caches/POSPendingCatalog,
        // so the coordinator performs a real move into the staging directory.
        let source = fileManager.temporaryDirectory
            .appendingPathComponent("mock-bg-download-\(UUID().uuidString)-\(name)")
        try Data("{}".utf8).write(to: source)
        return source
    }
}

/// Fails every move, so the coordinator cannot stage the download and takes its fallback path.
private final class MoveFailingFileManager: FileManager {
    struct MoveError: Error {}

    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        throw MoveError()
    }
}
