# POS Security and PINs

POS checks [capabilities](../Modules/Sources/PointOfSale/Roles/Models/POSCapability.swift) to decide whether the current operator can perform a restricted action. [Admin and Cashier](../Modules/Sources/PointOfSale/Roles/Models/POSLocalRole.swift) are hardcoded presets. Admin has all seven capabilities. Cashier has the three capabilities to process sales, view orders and apply coupons. Both presets include these three capabilities, so POS does not check them locally.

Each PIN unlocks its preset for one store on one device. Both presets use the signed-in WordPress account. A PIN does not identify a person, change server permissions or secure the device. If the API endpoint contract is missing, report its permissions as unknown.

## Main app

- **Windows and scenes.** [POSLockPresentationHost](../Modules/Sources/PointOfSale/Roles/Views/POSLockPresentationHost.swift) owns the PIN window and the privacy cover. A covered scene can still be unlocked. When changing windows or native presentations, check [focus and accessibility](../WooCommerce/WooCommerceTests/POS/POSLockPresentationTests.swift) during lock and after dismissal.
- **Relaunch and navigation.** [POSContainment](../WooCommerce/Classes/POS/TabBar/POSContainment.swift) can block [incoming routes](../WooCommerce/Classes/SceneDelegate.swift) before POS appears. If POS must reopen, follow [AppCoordinator](../WooCommerce/Classes/ViewRelated/AppCoordinator.swift) and [MainTabBarController](../WooCommerce/Classes/ViewRelated/MainTabBarController.swift) before presenting other screens. See [launch and exit tests](../WooCommerce/WooCommerceTests/ViewRelated/MainTabBarControllerTests.swift).
- **Sign-out and recovery.** Keep [Forgot PIN](../WooCommerce/Classes/POS/Adaptors/POSPINRecoveryService.swift) separate from [logged-out cleanup](../WooCommerce/Classes/POS/Adaptors/POSRolesLoginCleanup.swift). A missing store selection alone is no reason to clear PINs. Check [sign-in during cleanup](../WooCommerce/WooCommerceTests/AppCoordinatorTests.swift).

## POS actions

- Check the required capability for each restricted action. [POSRolesAnalytics](../Modules/Sources/PointOfSale/Analytics/POSRolesAnalytics.swift) reports the full preset in `operator_pos_capabilities`, including the three shared capabilities. Do not use this field for access checks.
- Use the session from [POSLaunchView](../Modules/Sources/PointOfSale/Roles/Views/POSLaunchView.swift). [Keep POS locked](../Modules/Sources/PointOfSale/Roles/Providers/DefaultPOSAccessSession.swift) if the [PIN store](../Modules/Sources/PointOfSale/Roles/Services/POSLocalPINStore.swift) cannot be read.
- Route every entry to a restricted action through [POSManagerOverrideHandler.gate](../Modules/Sources/PointOfSale/Roles/Models/POSManagerOverrideHandler.swift). Follow [coupon creation](../Modules/Sources/PointOfSale/Presentation/ItemListView.swift) or [refunds](../Modules/Sources/PointOfSale/Presentation/Orders/POSOrderDetailsView.swift). Approval covers one action and keeps Cashier active. After a delay, recheck the original scope with `session.isCurrent(scope)`.
- Follow [Security settings](../Modules/Sources/PointOfSale/Roles/Models/POSSecuritySettingsController.swift) for PIN changes. Open [authenticated store pages](../Modules/Sources/PointOfSale/Roles/Views/POSAuthenticatedStorePage.swift) through [createAuthenticatedWebView](../WooCommerce/Classes/POS/Adaptors/POSServiceLocatorAdaptor.swift). Check live access on restore. One-off approval does not grant page access.

## Input and payments

- Check [window activity tracking](../Modules/Sources/PointOfSale/Roles/Services/POSAutoLockWindowAttacher.swift) before adding form callbacks. [Test](../Modules/Tests/PointOfSaleTests/Roles/POSAutoLockWindowAttacherTests.swift) the last rapid edit and programmatic prefill separately.
- Check [payment](../Modules/Sources/PointOfSale/Models/PointOfSalePaymentState.swift) and [refund](../Modules/Sources/PointOfSale/Models/POSOrderListModel.swift) state for idle and manual lock. Background lock is separate. Preserve checkout. A timeout does not confirm cancellation. See [payment restart](../Modules/Tests/PointOfSaleTests/Controllers/POSPaymentModelTests.swift) and [interrupted refund tests](../Modules/Tests/PointOfSaleTests/Models/POSOrderListModelTests.swift).
