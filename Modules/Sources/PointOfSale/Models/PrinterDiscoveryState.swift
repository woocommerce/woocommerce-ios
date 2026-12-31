import struct Yosemite.PrinterDevice

/// The state of an in-progress printer discovery, for presentation.
///
/// Mirrors the card-reader connection flow: the first discovered printer is offered on its own
/// (`foundOne`), and Keep Searching lists every printer found so far (`foundMultiple`). That list can
/// hold a single printer until the search finds more.
public enum PrinterDiscoveryState: Hashable, Identifiable, Sendable {
    public var id: Self {
        self
    }

    case idle
    case searching
    case noPrintersFound
    case foundOne(PrinterDevice)
    case foundMultiple([PrinterDevice])
    case connecting(PrinterDevice)
    /// The search itself failed, for example because Bluetooth is off.
    case discoveryFailed
    /// Connecting to the chosen printer failed.
    case error
}
