---
paths:
  - "Modules/Sources/PointOfSale/**"
  - "Modules/Tests/PointOfSaleTests/**"
  - "WooCommerce/Classes/POS/**"
---

# Point of Sale (POS)

`Modules/Sources/PointOfSale/` is a self-contained, iPad-first SwiftUI module, reached as a tab through `POSTabCoordinator`. It does not use the main app's patterns (Yosemite Flux, UIKit, `ServiceLocator`, coordinators), and main app code does not use its patterns. See the [module architecture](../../Modules/Sources/PointOfSale/README.md). Read [POS Security and PINs](../../docs/pos-roles.md) when changing POS actions, authenticated links, forms, payments, refunds or PINs. App-side integration and adaptors: `WooCommerce/Classes/POS/`. Build and test the module with the `PointOfSale` scheme; its tests are in `Modules/Tests/PointOfSaleTests/` and mostly use Swift Testing. For `WooCommerce/Classes/POS/`, use the `WooCommerce` scheme and `WooCommerce/WooCommerceTests/POS/`.

## Structure

- `PointOfSaleAggregateModel` is the single coordinator of globally shared POS state.
- Controllers (`Controllers/`) own domain-specific shared state and use Services. They are not view models.
- Services are stateless async wrappers around Yosemite or external resources.
- Views act as their own view models: `@State` for local state, `@Environment` for shared state. Leaf views take the state they need, not the whole aggregate model.
- `ViewHelpers/` are stateless: pass data in, never store it.
- Expose state as enums that cover every valid case, not raw model objects.
- Dependencies enter through `POSDependencyProviding` and are read from the environment, for example `@Environment(\.posAnalytics)` and `@Environment(\.posExternalNavigation)`. A new external dependency extends `POSDependencyProviding` and gets an adaptor in `WooCommerce/Classes/POS/`.

- Analytics events with properties go in `Modules/Sources/PointOfSale/Analytics/`, not in the app target.

## UI

- Spacing and padding come from `POSMetrics`, which adapts to phone: `@Environment(\.posMetrics) private var metrics`, then `metrics.spacing.medium`, `metrics.padding.medium` or `.posPadding(\.medium)`. Previews use `POSMetrics.regular`. The `pos_metrics_spacing` SwiftLint rule fails numeric or default padding and spacing. `pos_stack_spacing` fails a stack without `spacing`: use `metrics.spacing.none` next to a `Spacer`, where the SwiftUI default is 0.
- Sizes that several views share are `POSMetrics` tokens (`metrics.rowImageSize`). A one-off limit is a named constant in its view. The `pos_hardcoded_frame_size` SwiftLint rule fails numbers in `.frame(...)`; previews disable it inline.
- Fonts come from `POSFontStyle` (`.font(.posBodyMediumBold)`) and colors from `Color+POSColorPalette` (`.posPrimary`, `.posSurface`, `.posError`). No system fonts or hardcoded values.
- Add `#Preview` blocks that show the iPad layout. Build their state with `POSPreviewHelpers.makePreviewAggregateModel(...)` from `Utils/PreviewHelpers.swift`, whose mock controllers and services are `#if DEBUG`.

## Card-present payments

After a change to the cart, the order sync or a payment, run `/usr/bin/python3 Scripts/AgentTools/suite.py Modules/Tests/PointOfSaleTests/Checkout/CheckoutEventOrderTests.swift`. Add new checkout actions and states to `CheckoutWorld`.

Views observe `POSPaymentModel` (`Controllers/POSPaymentModel.swift`, `@Observable` and `@MainActor`), which owns payment state and uses the `CardPresentPaymentFacade` protocol. The implementation, `CardPresentPaymentService` in `WooCommerce/Classes/POS/Adaptors/Card Present Payments/`, dispatches `CardPresentPaymentAction` to Yosemite and the Hardware module (Stripe Terminal) and reaches the app's `CollectOrderPaymentUseCase` through `CardPresentPaymentCollectOrderPaymentUseCaseAdaptor`.

- The facade exposes long-lived publishers (`paymentEventPublisher`, `readerConnectionStatusPublisher`, `cardReaderUpdateStatePublisher`) and async `connectReader`, `collectPayment`, `cancelPayment` and `disconnectReader`.
- `POSPaymentModel` has two subscription scopes. `cancellables` holds reader connection, update state, onboarding and alerts. `paymentSessionCancellables` holds one payment's state and inline messages, so one payment cannot leak into the next.
- `PointOfSalePaymentState` has `card` and `cash` sub-states. Card flow: `idle` → `validatingOrder` → `preparingReader` → `acceptingCard` → `cardInserted` → `processingPayment` → `cardPaymentSuccessful`, with `validatingOrderError`, `paymentIntentCreationError` and `paymentError`.
- `POSPaymentOrderProviding` abstracts where the order comes from (`POSCartPaymentOrderProvider` for the cart), set per caller through `POSPaymentFlowConfiguration`. Cash payments go through `POSCashPaymentHandling`, which marks the order paid without hardware.
