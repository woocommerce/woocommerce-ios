import Foundation
import Synchronization
import Testing
@testable import WooCommerce

struct ThrottlerTests {
    @Test
    func test_throttle_when_frames_arrive_continuously_then_detection_continues_before_input_stops() async throws {
        // Given
        let queue = DispatchQueue(label: "throttler.tests")
        let throttler = Throttler(seconds: 0.1, queue: queue)
        let count = Mutex(0)

        // When
        for _ in 0..<30 {
            queue.sync {
                throttler.throttle { count.withLock { $0 += 1 } }
            }
            try await Task.sleep(for: .milliseconds(16))
        }
        queue.sync { throttler.cancel() }

        // Then
        #expect(count.withLock { $0 } >= 3)
    }

    @Test
    func test_throttle_when_a_new_frame_arrives_before_submission_then_only_the_latest_runs() {
        // Given
        let queue = DispatchQueue(label: "throttler.tests")
        let throttler = Throttler(seconds: 0.1, queue: queue)
        let frames = Mutex<[Int]>([])

        // When
        queue.sync {
            throttler.throttle { frames.withLock { $0.append(1) } }
            throttler.throttle { frames.withLock { $0.append(2) } }
        }
        queue.sync {}

        // Then
        #expect(frames.withLock { $0 } == [2])
    }

    @Test
    func test_cancel_when_submission_is_pending_then_cancels_the_frame() {
        // Given
        let queue = DispatchQueue(label: "throttler.tests")
        let throttler = Throttler(seconds: 0.1, queue: queue)
        let processed = Mutex(false)

        // When
        queue.sync {
            throttler.throttle { processed.withLock { $0 = true } }
            throttler.cancel()
        }
        queue.sync {}

        // Then
        #expect(!processed.withLock { $0 })
    }
}
