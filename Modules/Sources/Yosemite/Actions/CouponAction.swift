import Foundation

/// Defines the `actions` supported by the `CouponStore`.
///
public enum CouponAction: Action, Sendable {

    /// Retrieves and stores Coupons for a site
    ///
    /// - `siteID`: the site for which coupons should be fetched.
    /// - `pageNumber`: page of results based on the `pageSize` provided. 1-indexed.
    /// - `pageSize`: number of results per page.
    /// - `onCompletion`: invoked when the sync operation finishes.
    ///     - `result.success(Bool)`: value indicates whether there are further pages to retrieve.
    ///     - `result.failure(Error)`: error indicates issues syncing the specified page.
    ///
    case synchronizeCoupons(siteID: Int64,
                            pageNumber: Int,
                            pageSize: Int,
                            onCompletion: @MainActor @Sendable (Result<Bool, Error>) -> Void)

    /// Deletes a coupon for a site given its ID
    ///
    /// - `siteID`: ID of the site that the coupon belongs to.
    /// - `couponID`: ID of the coupon to be deleted.
    /// - `onCompletion`: invoked when the deletion finishes.
    ///
    case deleteCoupon(siteID: Int64,
                      couponID: Int64,
                      onCompletion: @MainActor @Sendable (Result<Void, Error>) -> Void)

    /// Updates a coupon for a site given its ID and returns the updated coupon if the request succeeds.
    ///
    /// - `coupon`: the coupon to be updated.
    /// - `siteTimezone`: the timezone configured on the site (also know as local time of the site).
    /// - `onCompletion`: invoked when the update finishes.
    ///
    case updateCoupon(_ coupon: Coupon,
                      siteTimezone: TimeZone?,
                      onCompletion: @MainActor @Sendable (Result<Coupon, Error>) -> Void)

    /// Creates a coupon for a site given its ID and returns the created coupon if the request succeeds.
    ///
    /// - `coupon`: the coupon to be created.
    /// - `siteTimezone`: the timezone configured on the site (also know as local time of the site).
    /// - `onCompletion`: invoked when the creation finishes.
    ///
    case createCoupon(_ coupon: Coupon,
                      siteTimezone: TimeZone?,
                      onCompletion: @MainActor @Sendable (Result<Coupon, Error>) -> Void)

    /// Loads analytics report for a coupon with the specified coupon ID and site ID.
    ///
    /// - `siteID`: ID of the site that the coupon belongs to.
    /// - `couponID`: ID of the coupon to load analytics report for.
    /// - `startDate`: the start of the date range to fetch report for.
    /// - `onCompletion`: invoked when the creation finishes.
    ///
    case loadCouponReport(siteID: Int64,
                          couponID: Int64,
                          startDate: Date,
                          onCompletion: @MainActor @Sendable (Result<CouponReport, Error>) -> Void)

    /// Loads top most active coupons report within the specified time range and site ID.
    ///
    /// - `siteID`: site ID.
    /// - `numberOfCouponsToLoad`: Number of coupons to load.
    /// - `timeRange`: Time range to fetch report for.
    /// - `siteTimezone`: site's timezone.
    /// - `onCompletion`: invoked when the reports are fetched.
    ///
    case loadMostActiveCoupons(siteID: Int64,
                               numberOfCouponsToLoad: Int,
                               timeRange: StatsTimeRangeV4,
                               siteTimezone: TimeZone,
                               onCompletion: @MainActor @Sendable (Result<[CouponReport], Error>) -> Void)

    /// Search Coupons matching a given keyword for a site
    ///
    /// - `siteID`: the site for which coupons should be fetched.
    /// - `keyword`: the keyword to match the results with.
    /// - `pageNumber`: page of results based on the `pageSize` provided. 1-indexed.
    /// - `pageSize`: number of results per page.
    /// - `shouldPersistResults`: whether the results are saved to storage. Pass `false` for transient searches.
    /// - `onCompletion`: invoked when the search finishes, with the fetched coupons.
    ///
    case searchCoupons(siteID: Int64,
                       keyword: String,
                       pageNumber: Int,
                       pageSize: Int,
                       shouldPersistResults: Bool = true,
                       onCompletion: @MainActor @Sendable (Result<[Coupon], Error>) -> Void)

    /// Retrieve a Coupon for a site given the coupon ID
    ///
    /// - `siteID`: the site for which coupons should be fetched.
    /// - `couponID`: ID of the coupon to be retrieved.
    /// - `onCompletion`: invoked upon completion.
    ///
    case retrieveCoupon(siteID: Int64,
                        couponID: Int64,
                        onCompletion: @MainActor @Sendable (Result<Coupon, Error>) -> Void)

    case validateCouponCode(code: String,
                            siteID: Int64,
                            onCompletion: @MainActor @Sendable (Result<Bool, Error>) -> Void)

    /// Loads the coupons from a site given the coupon IDs
    ///
    /// - `siteID`: the site for which coupons should be fetched.
    /// - `couponIDs`: IDs of the coupons to be retrieved.
    /// - `onCompletion`: invoked upon completion.
    ///
    case loadCoupons(siteID: Int64,
                     couponIDs: [Int64],
                     onCompletion: @MainActor @Sendable (Result<[Coupon], Error>) -> Void)
}
