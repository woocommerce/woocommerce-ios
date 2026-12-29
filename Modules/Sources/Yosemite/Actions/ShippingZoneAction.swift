import Foundation

// MARK: - ShippingZoneAction: Defines all of the actions supported by the ShippingZoneStore.
//
public enum ShippingZoneAction: Action {

    /// Synchronizes the shipping zones of the provided `siteID` with their enabled methods.
    ///
    case synchronizeShippingZones(siteID: Int64, completion: @Sendable (Result<Void, Error>) -> Void)
}
