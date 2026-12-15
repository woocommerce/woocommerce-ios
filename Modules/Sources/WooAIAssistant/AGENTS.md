# WooAIAssistant

An in-app conversational agent for WooCommerce merchants. The agentic loop runs client-side: it streams turns from a remote chat endpoint, dispatches local tools, and renders entity cards that deep-link into existing app screens. Entry is a dismissible dashboard card (`DashboardCard.CardType.aiAssistant` → `AIAssistantDashboardCard`) that presents `AIAssistantChatScreen` as a full-screen cover. `WooCommerce/Classes/AIAssistant/AIAssistantEligibilityChecker.swift` gates it by `FeatureFlag.wooAIAssistant`, a remote kill switch and site type. It is gated by a remote kill switch (`RemoteFeatureFlag.wooAIAssistant`) and site-type eligibility (`AIAssistantEligibilityChecker`).

## Decisions

- **Client-side loop.** No server-side agent sits between the model and the app. iOS and Android run the same loop shape so guardrails stay in code.
- **Swappable seams.** Tools come from the `ToolRegistry` protocol (`RESTToolRegistry` today; an MCP-backed registry can be added beside or instead of it). Chat comes from the `AIChatService` protocol (`AIApiProxyChatService` today). Neither swap touches the orchestrator.
- **REST tools first**, because REST is faster, more reliable and keeps the context small. Tools call REST directly through `WCRESTClient`; a later move to Yosemite-backed tools goes through the `ToolRegistry` seam.
- **Chat endpoint `woo-mobile-ai/chat/completions`**: a WPCOM proxy that authenticates with the user's WPCOM OAuth token, sets the AI feature header and enforces per-user quotas server-side. No client-side token minting.
- **Model** is set in `AssistantConfiguration`. Before you change it for cost or speed, ask the user to run `/woo-ai-smoke` (manual-only) with scenarios that chain several tools in one turn.
- **Lists and reads return detailed payloads**, so the model rarely needs a per-entity follow-up call.
- **Binary, code-controlled safety.** Tools are `.safe` (reads) or `.unsafe` (any write). Unsafe calls gate on a deterministic confirmation built from a pre-write snapshot; the model cannot override it. Destructive actions such as refunds or deletions stay manual in the app.
- **Cards carry typed entity references, not URLs**, and taps open native screens through the host navigation adaptor.
- **Bounded sliding window** instead of persistence; size in `AssistantConfiguration`.
- **Prompt and tool catalog version in lockstep with Android** (`AssistantTelemetryConstants`).

## Architecture

```
AssistantChatView
  -> AssistantController                          (@Observable, @MainActor)
      -> AgenticChatBackend                       (long-lived per session)
          -> SlidingWindowHistoryBudgeter
          -> AgenticLoopOrchestrator              (actor)
              -> AIChatService                    (SSE chat over WPCOM OAuth bearer)
              -> RESTToolRegistry                 (local REST tools)
              -> SafetyPolicy                     (confirmation gate)
              -> AssistantTelemetryTracker        (per-turn events)
```

Each user turn opens an `AsyncThrowingStream<AssistantEvent, Error>`. The controller drains it on the main actor, the backend keeps transcript state across turns, and the orchestrator runs a bounded number of iterations. `AIAssistantChatScreen.onAppear` gets the session from `AIAssistantSessionStore.shared.session(for: siteID)`; `AIAssistantDependencyAdaptor.default(...)` supplies the chat service, tool registry, safety policy and system prompt.

Host integration goes through `Protocols/`: `AssistantExternalNavigationProviding` opens app screens for card taps from the typed entity IDs that cards emit (the module never owns navigation state), and `AssistantExternalViewProviding` embeds host views. Implementations are app-target adaptors such as `AIAssistantExternalNavigationAdaptor`. Embedded host views couple the module to host UI; prefer module-owned views as surfaces mature.

## Agentic loop

`AgenticLoopOrchestrator` caps iterations per turn and calls per tool per turn (both caps are defined there). It is an actor because unsafe dispatch suspends on a `CheckedContinuation<Bool, Never>` stored in `pendingDecisions` until the UI calls `confirm(proposalID:)` or `cancel(proposalID:)` through `AgenticChatBackend`. Tool dispatch dedupes by canonical signature, in-flight, prior call and within a batch, and injects one-shot nudges for empty results, repeats and loops. Every terminating path emits a typed outcome in `.terminated` (`Loop/LoopOutcome.swift`, mapped in `State/AssistantController.swift`); the iteration-cap path also yields a soft closing text.

## Chat service

`AIApiProxyChatService` streams SSE; framing, UTF-8 boundaries and tool-call delta assembly live in `SSEParser` and `AIChatServiceSupport`. The bearer comes through `WPCOMTokenProviding` (`AIApiProxyTokenAdaptor` in production, `ConstantWPCOMTokenProvider` in the smoke harness).

Proxy error contract: non-streaming failures are non-2xx bodies; streaming failures can be an HTTP 200 with an error envelope or an HTTP 200 that closes with zero SSE frames. Decode the envelope into `AssistantError`, and surface a stream with no decodable chunk as an upstream failure, not an empty turn.

Retry only before any event has crossed the stream, and only for generic transient 429s. Never retry `woo_mobile_ai_user_rate_limit`: it is a per-user quota that a retry cannot clear and it adds load to the server limiter.

## Tools

Tools live in `Tools/Implementations/`. Each `AITool` has a name, JSON parameter schema, description and `AIToolSafetyLevel`. `RESTToolDispatch` bounds `per_page`, routes through `WCRESTClient` and maps non-2xx to `ToolResult.Failed`.

Tool results have two channels, and the split is absolute: `structured` is compact and goes back to the model; `uiStructured` is full-fidelity, app-only and extracted only for `show_cards`. Keep list payloads summarized in `structured`.

A new tool needs its implementation, registration in `AIAssistantDependencyAdaptor` (production) and registration in `WooAssistantHeadless` (smoke). The two catalogs are mirrored lists, not a shared source.

## Cards

`show_cards` is the only path that emits `.cardRender`. It takes a small batch of `{family, id}` references; `Tools/Cards/CardReferenceResolver.swift` and `Tools/Cards/CardFamily.swift` define the families and fetch strategies. On success the orchestrator pairs each card with a synthetic tool call ID and emits `.toolResult` plus `.cardRender`. `MessageCardHost` routes through `TypedCardDispatcher.Route` to typed `EntityCard<Payload, Row>` views, with `RawJSONCard` as the fallback. Synthetic-ID parsing and first-wins `(family, id)` dedupe live in `MessageBubble` and are mirrored in `WooAssistantHeadless`.

A new card family touches `CardFamily`, `CardReferenceResolver`, `ShowCardsTool` (parsing and rejection codes), `MessageCardHost`/`TypedCardDispatcher` and the telemetry reducer in `Telemetry/`.

## Safety

`SafetyPolicy.decision(for:arguments:tool:)` runs before every dispatch. `DefaultSafetyPolicy` executes `.safe` tools and returns `.requireConfirmation(preview:)` for `.unsafe`; `DefaultConfirmationPreviewBuilder` builds the preview and `DefaultConfirmationSnapshotResolver` fetches the pre-write state with a GET.

## Telemetry

`AssistantTelemetryConstants` pins the prompt version, tool catalog version and completion stack ID on every event. `AssistantController` emits turn-level events and `AgenticLoopOrchestrator` emits tool and card events. Unknown tool names are canonicalized so hallucinated names never reach telemetry. `WooAssistantTelemetryTracker` in the app target maps module events to `WooAnalyticsEvent.aiAssistant*` factories.

## History budgeting

`SlidingWindowHistoryBudgeter` runs in `AgenticChatBackend.send` before each turn: it prepends the system prompt, keeps the most recent messages in the window, and trims a leading orphan `tool` message or an assistant turn whose `tool_call` IDs are not all matched in the window, because orphan tool messages cause OpenAI 400 errors. The orchestrator does not re-budget.

## Smoke harness

`Headless/` exists only for `/woo-ai-smoke`; the app never creates `WooAssistantHeadless`. It mirrors production wiring (tools, safety policy, prompt) but calls the site through `HeadlessURLSessionWCRESTClient`, uses a higher iteration cap, and supports a read-only mode and a configurable confirmation policy. Each turn returns a `ConversationTurnResult` whose cards follow the SwiftUI dedupe rules. Run smokes in a subagent; the log volume is large.

## Testing

Tests in `Modules/Tests/WooAIAssistantTests/` mirror the source layout. For module-only changes, build and test with `-scheme WooAIAssistant`; app-target tests under `WooCommerceTests/` run on CI. Slow test runs almost always come from a hanging continuation-based mock: fix the mock, not the runner.

## Anti-patterns

- Card JSON in model text, a second card-render path, or full entity payloads in `structured`.
- Bypassing the history budgeter.
- A write tool that is not `.unsafe`, or a third safety tier.
- Retrying after data crossed the stream, or retrying the per-user quota error.
- Changing `promptVersion` or `toolCatalogVersion` without Android.
- In tests: `Task.sleep`, `Task.yield`, `NSLock`, `OSAllocatedUnfairLock`, `DispatchSemaphore`, `@unchecked Sendable`, or `static` helpers such as `Self.awaitX(...)` that hide shared state. Mocks are synchronous; drive the unit's own async surface.
