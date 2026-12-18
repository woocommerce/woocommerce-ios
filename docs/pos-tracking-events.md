# POS tracking events

## Add an event

1. Add the event name to [`WooAnalyticsStat`](../Modules/Sources/WooFoundationCore/Analytics/WooAnalyticsStat.swift).
2. Add a typed factory to [`WooAnalyticsEvent.PointOfSale`](../Modules/Sources/PointOfSale/Analytics/WooAnalyticsEvent+PointOfSale.swift). Keep property names and values in the factory.
3. Send the event through the injected `POSAnalyticsProviding` dependency. For payment events, use [`POSCollectOrderPaymentAnalyticsTracking`](../Modules/Sources/PointOfSale/Analytics/POSCollectOrderPaymentAnalyticsTracking.swift) and its [app adaptor](../WooCommerce/Classes/POS/Adaptors/POSCollectOrderPaymentAnalyticsAdaptor.swift).
4. Add tests for the event and its properties. The [checkout timing tests](../WooCommerce/WooCommerceTests/POS/Analytics/POSCheckoutTimingTests.swift) cover the shared Android and iOS scenarios and the event wrapper rules.

## Checkout timing

The POS payment adaptor adds timing fields to these payment outcome events when their start times are available.

The table shows the `WooAnalyticsStat` names without prefixes. In POS mode, [TracksProvider](../WooCommerce/Classes/Analytics/TracksProvider.swift) adds `pos_`. The application adds its own prefix. Use the full name in Tracks queries, such as `woocommerceios_pos_card_present_collect_payment_success`.

| Event | Outcome |
| --- | --- |
| `card_present_collect_payment_success` | The card payment succeeded. This includes Interac. |
| `card_interac_collect_payment_success` | The same Interac sale, with the same timings and no order ID, amount or currency. |
| `card_present_collect_payment_failed` | The card payment failed. |
| `cash_collect_payment_success` | The cash payment succeeded. |

`sync_strategy` records the product source selected for the POS session. Its value is `local_catalog`, `remote`, or `unknown`. The coordinator selects the source and passes it to the payment analytics adaptor when the session starts. The value stays fixed for that session. A new POS session can select a different source.

| Optional elapsed field | When measurement starts |
| --- | --- |
| `pos_time_since_checkout_started_ms` | The app enters `PointOfSaleAggregateModel.checkOut()`, before order synchronization. |
| `pos_time_since_order_sync_completed_ms` | Order synchronization returns a successful `.newOrder` result for this checkout. |
| `pos_time_since_payment_confirmed_ms` | The collection receives its first processing-completion callback with a confirmed intent. This includes reuse of an already confirmed intent. |

Each field records integer milliseconds from its start time to the outcome event. These periods overlap. They do not measure first display or physical card touch.

The timers use `ContinuousClock`. This clock includes device sleep and does not depend on date or time corrections. The adaptor reads the clock once per outcome. Both Interac events use the same reading. Zero is valid. If a start time is unavailable or a duration is negative, the event wrapper omits the field and removes any previous value for it.

Cash events omit confirmation timing. The adaptor also omits `pos_time_since_reader_ready_ms` because the reader callback does not identify the payment operation.

## Payment confirmation

The [payment store](../Modules/Sources/Yosemite/Stores/CardPresentPaymentStore.swift) calls processing completion after it receives a confirmed intent and before backend capture. Android native card and Tap to Pay flows check the receipt URL before capture. iOS does not require this check. The adaptor records the confirmation time before it checks the payment method.

Canceled collections do not set a new confirmation timestamp. Scan to Pay and Mark as Paid success events are outside the outcome timing rules.

## Query Interac sales

Both iOS events measure through the app's final payment success callback. After a capture error, the app can verify success with Stripe without checking whether the store saved the payment. If the refreshed intent has no known method, POS analytics keeps the original Interac label only after the intent ID and order match and Stripe confirms success.

Count only the generic card success to avoid counting the sale twice. Remove the second line to include all cards.

```sql
WHERE eventname = 'woocommerceios_pos_card_present_collect_payment_success'
  AND element_at(eventprops, 'payment_method_type') = 'card_interac'
```

Older iOS builds sent the supplemental event at processing completion without timings. Android's native reader flow still does this. For cross-platform analysis, use the generic success on each platform. iOS marks the tap when processing starts. Android's native reader flow marks it later, at capture.

Cast elapsed values to numbers before subtracting. The legacy fields `milliseconds_since_order_sync_success` (sync), `milliseconds_since_reader_ready_to_collect_payment` (ready) and `milliseconds_since_card_tapped` (tap) can be zero when a marker is missing. Zero is valid for the newer checkout and preparation timers.

| Step | Milliseconds | When to include the step |
| --- | --- | --- |
| Order creation | `pos_time_since_checkout_started_ms` minus `pos_time_since_order_sync_completed_ms` | Both exist and the result is nonnegative. |
| Order sync to reader ready, including connection time | sync minus ready | This checkout has `pos_time_since_order_sync_completed_ms` and sync ≥ ready > 0. |
| Reader preparation alone | `milliseconds_from_order_sync_to_reader_ready` | The field exists. |
| Waiting for the card | ready minus tap | ready ≥ tap > 0. |
| Card processing through success | tap | tap > 0. |

On builds that send `reader_ready_signal`, require it for calculations that use ready. A retry can retain an earlier attempt's legacy timestamp. If checkout reuses an unchanged order, omit order creation and the full sync-to-ready interval. Keep the sale for all other valid steps.

Do not add `milliseconds_waiting_for_reader_connection` to preparation. Connection waiting starts at the first customer interaction and can overlap order creation.

## Timer resets

The payment analytics adaptor stores three shared timestamps. It does not create separate timing objects for each checkout or payment attempt.

The [aggregate model](../Modules/Sources/PointOfSale/Models/PointOfSaleAggregateModel.swift) restarts checkout timing on every `checkOut()` call. This includes retries. The adaptor clears the synchronization and confirmation timestamps. The aggregate model ignores synchronization results from an earlier checkout. An unchanged-order result does not set a new synchronization timestamp.

Card success and failure read the timers and then clear confirmation. Cash reads checkout and synchronization timing without clearing card confirmation. Repeated confirmation callbacks keep the first timestamp until a card outcome or collection abandonment clears it.

A new cart or customer interaction clears all three timestamps. Scan to Pay and Mark as Paid success also clear them.

The app receives gateway and reader metadata before collection. The outcome callback runs after payment work and required success metadata checks finish. It creates the event and reads the timers without an asynchronous wait between these operations.

## Reader-ready timing

The adaptor adds these fields to `reader_ready_for_card_payment`, both card success events and `card_present_collect_payment_failed`.

| Optional field | Meaning |
| --- | --- |
| `reader_connected_at_checkout` | `true` or `false`: whether a reader was connected when the customer interaction started. Omitted until the app receives its first reader status. |
| `milliseconds_waiting_for_reader_connection` | From the customer interaction start to the first reader connection. Only sent when no reader was connected at the start. |
| `milliseconds_from_order_sync_to_reader_ready` | From the latest of order sync, the latest reader connection and the start of the current payment attempt, to reader-ready. |
| `reader_ready_signal` | `input_requested`. Android also sends `collection_started` for Tap to Pay. |

Reader-ready is the first card input request from the reader in a payment attempt. A repeated input request in the same attempt does not stamp again, so `reader_ready_for_card_payment` fires once per attempt. The legacy `waiting_time` on that event comes from the same request.

An attempt starts when POS validates the order or prepares the reader, including a retry. The attempt start and reader-ready stamps clear when a collection starts, when an attempt starts and on every card outcome. A retry therefore never reports the previous attempt, and time on the previous attempt's error screen does not count as preparation.

A reconnect before reader-ready can move the start of preparation later. A reconnect after reader-ready does not change that attempt's preparation. Connection waiting always ends at the first connection.

The durations are integer milliseconds from the same `ContinuousClock` as checkout timing. The event omits negative durations. The legacy `waiting_time` and `milliseconds_since_*` fields keep their wall-clock definitions.

Outcomes carry no attempt ID. A late outcome from an earlier attempt, which needs overlapping callbacks, can use and clear the current attempt's timing.

## Cancellation

The POS `card_present_collect_payment_canceled` event omits all `milliseconds_since_*` and `pos_time_since_*` fields. It also omits `sync_strategy` and the reader-ready timing fields. It keeps the event name, cancellation source, reader, gateway, country and checkout count.

The app clears confirmation when it abandons collection, before asynchronous SDK cancellation completes. A delayed cancellation event does not clear a newer collection's confirmation. A new POS collection also clears confirmation before it starts.

If cancellation fails and the payment succeeds without another processing-completion callback, the success event omits `pos_time_since_payment_confirmed_ms`. After cancellation fails, a later processing-completion callback can set the timestamp again.

Removing the four legacy durations matches the current Android POS cancellation event. The cash flow also cancels card collection when the merchant selects cash. A cancellation event can therefore record automatic cleanup, rather than a merchant ending checkout. The legacy durations do not distinguish these cases and can mislead a cancellation latency comparison. The event still records that card collection was canceled.

All other legacy fields keep their definitions, types and units. Event names, checkout counter rules and payment behavior stay the same.

## Timing coverage

Filter Android and iOS events separately by app version and build. For each platform, start with the first verified released version and build that contains these fields. The release versions can differ. Events have no timing-version property.

Count all eligible outcome events when you calculate timing coverage. For each field, count events with and without the field. Report the missing count or rate.

A missing field means that its start time is unavailable or its duration is invalid. It does not mean zero. Use only events with the field when you calculate duration statistics. Keep measured zero values.

For confirmation coverage, count only card success and failure events. Cash omits this field. Exclude cancellation and supplemental Interac events from timing coverage counts.
