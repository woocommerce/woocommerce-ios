import Testing

@testable import Yosemite

@MainActor
struct AsyncPaginationTrackerTests {
    @Test
    func test_resync_when_called_from_two_tasks_then_the_first_page_is_synced_and_the_next_page_is_the_second() async throws {
        for _ in 0..<Constants.iterations {
            // Given
            let tracker = AsyncPaginationTracker()

            // When
            let resyncs = (0..<2).map { _ in
                Task { @MainActor in
                    try await tracker.resync { _ in
                        await Task.yield()
                        return true
                    }
                }
            }
            for resync in resyncs {
                try await resync.value
            }

            // Then
            var requestedPageNumbers: [Int] = []
            let nextPageSyncState = try await tracker.ensureNextPageIsSynced { pageNumber in
                requestedPageNumbers.append(pageNumber)
                return false
            }
            #expect(nextPageSyncState == .synced)
            #expect(requestedPageNumbers == [2])
            #expect(tracker.hasNextPage == false)
        }
    }
}

private extension AsyncPaginationTrackerTests {
    enum Constants {
        static let iterations = 200
    }
}
