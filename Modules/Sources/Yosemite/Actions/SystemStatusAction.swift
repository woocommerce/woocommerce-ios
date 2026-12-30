import Foundation

/// Defines all actions supported by `SystemPluginStore`
///
public enum SystemStatusAction: Action {

    /// Synchronize store information from the system status for a site given its ID.
    ///
    case synchronizeSystemInformation(siteID: Int64, onCompletion: @Sendable (Result<SystemInformation, Error>) -> Void)

    /// Fetch system status report for a site given its ID
    ///
    case fetchSystemStatusReport(siteID: Int64,
                                 detectUnexpectedResponses: Bool = false,
                                 onCompletion: @Sendable (Result<SystemStatusReport, Error>) -> Void)
}
