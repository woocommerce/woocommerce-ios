import Foundation

/// The connected printer's live paper and cover state, and the firmware version it reported when it connected.
public struct PrinterStatus: Equatable, Sendable {
    public enum Paper: Equatable, Sendable {
        case ready
        case nearEmpty
        case empty
    }

    public internal(set) var paper: Paper
    public internal(set) var isCoverOpen: Bool
    /// `nil` when the printer model doesn't report it.
    public let firmwareVersion: String?

    public init(paper: Paper, isCoverOpen: Bool, firmwareVersion: String?) {
        self.paper = paper
        self.isCoverOpen = isCoverOpen
        self.firmwareVersion = firmwareVersion
    }
}
