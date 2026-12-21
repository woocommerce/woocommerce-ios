import Foundation
import Synchronization
import Testing
@testable import WooCommerce

struct ScannerFrameSamplerTests {
    @Test
    func test_sample_when_a_new_frame_arrives_before_submission_then_only_the_latest_runs() {
        // Given
        let sampler = ScannerFrameSampler()
        let frames = Mutex<[Int]>([])

        // When
        sampler.queue.sync {
            sampler.sample { _ in frames.withLock { $0.append(1) } }
            sampler.sample { _ in frames.withLock { $0.append(2) } }
        }
        sampler.queue.sync {}

        // Then
        #expect(frames.withLock { $0 } == [2])
    }

    @Test
    func test_reset_when_detection_is_in_flight_then_old_results_stay_invalid_after_resume() throws {
        // Given
        let sampler = ScannerFrameSampler()
        let submitted = Mutex<[UUID]>([])
        sampler.sample { id in submitted.withLock { $0.append(id) } }
        sampler.queue.sync {}
        let previous = try #require(submitted.withLock { $0.first })
        #expect(sampler.isCurrent(previous))

        // When
        sampler.reset(paused: true)
        sampler.sample { id in submitted.withLock { $0.append(id) } }
        sampler.queue.sync {}
        #expect(!sampler.isCurrent(previous))
        #expect(submitted.withLock { $0.count } == 1)
        sampler.reset()
        sampler.sample { id in submitted.withLock { $0.append(id) } }
        sampler.queue.sync {}

        // Then
        #expect(!sampler.isCurrent(previous))
        #expect(submitted.withLock { $0.count } == 2)
        let current = try #require(submitted.withLock { $0.last })
        #expect(sampler.isCurrent(current))
    }

    @Test
    func test_reset_when_submission_is_pending_then_cancels_the_frame() {
        // Given
        let sampler = ScannerFrameSampler()
        let processed = Mutex(false)

        // When
        sampler.queue.sync {
            sampler.sample { _ in processed.withLock { $0 = true } }
            sampler.reset(paused: true)
        }
        sampler.queue.sync {}

        // Then
        #expect(!processed.withLock { $0 })
    }
}
