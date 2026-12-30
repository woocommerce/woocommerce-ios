import Foundation
import Testing
@testable import WooCommerce

struct TypingRhythmDetectorTests {
    @Test func test_recordEdit_when_three_edits_are_typing_speed_apart_then_detects_hand_typing() {
        // Given
        var detector = TypingRhythmDetector()

        // When
        let results = [0, 0.2, 0.4].map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [nil, nil, .handTyping])
    }

    @Test func test_recordEdit_when_edits_arrive_in_a_scanner_burst_then_detects_scanning_from_the_fourth_edit() {
        // Given
        var detector = TypingRhythmDetector()
        let burst = (0..<13).map { TimeInterval($0) * 0.01 }

        // When
        let results = burst.map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [nil, nil, nil] + Array(repeating: .scanning, count: 10))
    }

    @Test func test_recordEdit_when_a_scan_follows_a_pause_then_detects_scanning_not_hand_typing() {
        // Given
        var detector = TypingRhythmDetector()
        let edits: [TimeInterval] = [0, 0.3, 0.31, 0.32, 0.33, 0.34]

        // When
        let results = edits.map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [nil, nil, nil, nil, .scanning, .scanning])
    }

    @Test func test_recordEdit_when_three_edits_are_faster_than_typing_then_detects_nothing_yet() {
        // Given
        var detector = TypingRhythmDetector()

        // When
        let results = [0, 0.04, 0.08].map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [nil, nil, nil])
    }

    @Test func test_recordEdit_when_a_long_pause_breaks_the_run_then_counts_again_from_the_pause() {
        // Given
        var detector = TypingRhythmDetector()

        // When
        let results = [0, 0.2, 2.0, 2.2, 2.4].map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [nil, nil, nil, nil, .handTyping])
    }

    @Test func test_recordEdit_when_edits_are_exactly_the_maximum_interval_apart_then_detects_hand_typing() {
        // Given
        var detector = TypingRhythmDetector()

        // When
        let results = [0, 1.5, 3.0].map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [nil, nil, .handTyping])
    }

    @Test func test_recordEdit_when_typing_follows_a_scan_then_counts_the_last_scanned_edit_towards_hand_typing() {
        // Given
        var detector = TypingRhythmDetector()
        [0, 0.01, 0.02, 0.03].forEach { _ = detector.recordEdit(at: $0) }

        // When
        let results = [0.5, 0.7].map { detector.recordEdit(at: $0) }

        // Then
        #expect(results == [nil, .handTyping])
    }

    @Test func test_reset_when_a_run_was_in_progress_then_starts_a_new_run() {
        // Given
        var detector = TypingRhythmDetector()
        _ = detector.recordEdit(at: 0)
        _ = detector.recordEdit(at: 0.2)

        // When
        detector.reset()
        let result = detector.recordEdit(at: 0.4)

        // Then
        #expect(result == nil)
    }
}
