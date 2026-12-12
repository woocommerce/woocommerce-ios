import Foundation

/// Tells hand typing on a hardware keyboard apart from a barcode scanner, which types a whole code in one burst.
struct TypingRhythmDetector {
    enum Rhythm {
        case handTyping
        case scanning
    }

    /// Scanners send characters well under this apart, and people rarely type faster.
    private static let minimumHandTypingInterval: TimeInterval = 0.05
    private static let maximumHandTypingInterval: TimeInterval = 1.5
    /// A run, rather than one slow gap, so the pause before a scan's first character doesn't count as typing.
    private static let handTypedEditsInARow = 3
    /// Barcodes are longer than this, and a person is unlikely to make this many edits so quickly.
    private static let scannedEditsInARow = 4

    private var lastEditTime: TimeInterval?
    private var handTypedEditsInRun = 0
    private var scannedEditsInRun = 0

    /// Returns the rhythm once the latest edits form a run of hand typing or scanning, and `nil` until then.
    mutating func recordEdit(at time: TimeInterval) -> Rhythm? {
        defer { lastEditTime = time }
        guard let lastEditTime else {
            handTypedEditsInRun = 1
            scannedEditsInRun = 1
            return nil
        }
        let interval = time - lastEditTime
        let handTypingIntervals = Self.minimumHandTypingInterval...Self.maximumHandTypingInterval
        handTypedEditsInRun = handTypingIntervals.contains(interval) ? handTypedEditsInRun + 1 : 1
        scannedEditsInRun = interval < Self.minimumHandTypingInterval ? scannedEditsInRun + 1 : 1

        if handTypedEditsInRun >= Self.handTypedEditsInARow {
            return .handTyping
        }
        if scannedEditsInRun >= Self.scannedEditsInARow {
            return .scanning
        }
        return nil
    }

    mutating func reset() {
        lastEditTime = nil
        handTypedEditsInRun = 0
        scannedEditsInRun = 0
    }
}
