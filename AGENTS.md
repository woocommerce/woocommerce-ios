# WooCommerce iOS

The official WooCommerce mobile client, built by Automattic. A large Swift app: MVVM with Coordinators, SwiftUI and UIKit, Combine, and a Flux-style business logic layer (Yosemite).

## Before you finish a change

When the tests pass, read the whole diff again as a reviewer who wants to reject it. Write an answer to each question that applies in the PR draft. Give the test or the code line that proves each answer. "Looks fine" is not an answer.

- A mistake that you fix: where else is the same mistake? Search for the same pattern in the file and in the repo, and for the same rule in the other flows, such as another store type, payment method or screen. Fix each place that has the same cause. If you leave one, name it in the PR draft and say why.
- A request that you add, move or repeat: what does the user see when it fails, and how do they try again? What happens when the user goes back, changes the input or repeats the action before the answer arrives? Can it run twice, or leave data on the server that the app forgets?
- A lock, guard or disabled button that you remove or relax: search for each line that sets a state in which it is now open. List the lines in the PR draft, not only the states. For each line, say which request, payment or save can still run then, also after a retry of a later step and after a cancel. Test each path.
- A server value that you now use: what happens when it is missing, null or has another type?
- A view that you hide, add or move: is it also correct in the VoiceOver order and focus?
- A value that is also in a cache, in storage or on another screen: does each copy get the change?

Fix each problem that your change causes or makes easier to reach. Do not only report it. Then answer the questions again for the fix.

## Where things are

- `WooCommerce/Classes/` is the app source. App tests are in `WooCommerce/WooCommerceTests/`, with hand-written mocks in `Mocks/`.
- `Modules/Package.swift` defines the internal targets (Yosemite, Networking, Storage, WooFoundation, WooFoundationCore, Hardware, Experiments, PointOfSale, StoreDesignSystem, WooAIAssistant, and others) and their external dependencies. Module tests are in `Modules/Tests/<Module>Tests/`. `Fakes` (generated `.fake()`) and `TestKit` are test-only.
- `BuildTools/` holds the SwiftLint and Sourcery plugins. `Rakefile`, `fastlane/`, `docs/` and `RELEASE-NOTES.txt` are at the root.
- Agent tooling: skills in `.agents/skills/`, subagent definitions in `.agents/agents/`, rules in `.agents/rules/`. `docs/ai-tools.md` lists every helper, MCP server and AI CI workflow with its availability. When you add, change or remove one, update its row in the same change and check that the link resolves. Skill descriptions live in each `SKILL.md`.

## Rules by topic

Claude Code loads these automatically; rules with `paths:` load when you open a matching file. With other clients, read the rule before work on its topic.

- `.agents/rules/swift-style.md`: error handling and crash logging, RTL alignment, naming.
- `.agents/rules/testing.md`: new test files use Swift Testing; naming, mocks, async and Core Data test rules.
- `.agents/rules/localization.md`: reverse-DNS keys; when a string's value changes, change its key too.
- `.agents/rules/analytics.md`: adding and tracking events.
- `.agents/rules/remote-config.md`: hardcoded values that depend on something outside the app.
- `.agents/rules/data-model.md`: every Core Data model change needs a new model version, changelog entry and migration test.
- `.agents/rules/pos.md`: Point of Sale architecture.
- Read [POS Security and PINs](docs/pos-roles.md) for app windows, relaunch, routing and sign-out, or POS actions, API permissions, forms and payments.
- `Modules/Sources/WooAIAssistant/AGENTS.md`: the in-app assistant. It never loads automatically; read it only when you change that module.
- `.agents/rules/verification.md`: build output and evidence paths, simulator app dependencies.
- `.agents/rules/context-a8c.md`: optional internal context (Slack, P2, Linear, GitHub Enterprise).

## Build, test, lint

Run from the checkout root. Set up a clean checkout with the `bootstrap` skill.

```bash
xcodebuild -workspace WooCommerce.xcworkspace -scheme WooCommerce \
  -derivedDataPath "$PWD/DerivedData" \
  -destination 'platform=iOS Simulator,name=iPhone 16' build
```

- Run every test you add or change with [`/usr/bin/python3 Scripts/AgentTools/suite.py --base HEAD path/to/Tests.swift`](Scripts/AgentTools/README.md) and leave its cache in `~/Library/Caches/woo-local-tests`. Exit 0 means at least one test failed before the edit or with part of it undone, and all tests pass now. The first run can take a few minutes to compile, so start it in the background on an existing test of the affected code before you read that code.
- Check Swift changes with `/usr/bin/python3 Scripts/AgentTools/preflight.py --base origin/trunk`. Review each finding.
- Tests: use `test` instead of `build`, and narrow with `-only-testing:"WooCommerceTests/SomeTestClass"` or `.../SomeTestClass/test_method_name`.
- When a change stays inside one module, use that module's scheme (`Yosemite`, `PointOfSale`, ...) with `-only-testing:"<Module>Tests/..."`. It builds much faster. Use the `WooCommerce` scheme only when the app target changed.
- If `iPhone 16` is not installed: `xcrun simctl list devices available | grep -E "iPhone [0-9]" | tail -5`.
- Do not add `-sdk iphonesimulator`. It forces the iOS SDK on the watchOS `WatchWidgetsExtension` target as well, which then compiles the wrong `#if os(watchOS)` branch of `WooCommerce/StoreWidgets/StoreWidgetTheme.swift` and fails with `reference to member 'accent' cannot be resolved`. `-destination` already selects the platform for each target.
- UI tests need the local mock server (`rake mocks`) and the `WooCommerceUITests` scheme.

Lint (add `--fix` to autocorrect):

```bash
pushd BuildTools && export SDKROOT=$(xcrun --sdk macosx --show-sdk-path) && \
  swift package plugin --allow-writing-to-directory .. \
  --allow-writing-to-package-directory swiftlint --working-directory .. --quiet && popd
```

Code generation, for `copy()` (`GeneratedCopiable`), `.fake()` (`GeneratedFakeable`) and the Design System demo token catalogs. Run it after you change a conforming type, and after you add, rename or remove a StoreDesignSystem token (`StoreTokenCatalogTests` fails until the catalogs are regenerated). Keep `-c release`: the debug Sourcery build crashes on specifiers such as `isolated`.

```bash
pushd BuildTools && export SDKROOT=$(xcrun --sdk macosx --show-sdk-path) && \
  swift package -c release plugin --allow-writing-to-directory .. \
  --allow-writing-to-package-directory sourcery-command --disableCache && popd
```

## Architecture

```
WooCommerce app (views, view models, coordinators)
  +--> PointOfSale (separate SwiftUI module, see .agents/rules/pos.md)
  +--> Yosemite (Actions, Stores, Dispatcher)
         +--> Networking (Remotes, Mappers, immutable Decodable models)
         +--> Storage (Core Data)
```

- The app target reaches business logic only through Yosemite. Do not import Networking or Storage from app code; existing type aliases are the exception. Only Yosemite changes Storage entities.
- Yosemite re-exports Networking models as read-only types. Make modified copies with `copy()` and test data with `.fake()`.
- Work goes through Yosemite actions: `ServiceLocator.stores.dispatch(ProductAction.retrieveProduct(siteID: siteID, productID: productID) { result in ... })`. A new endpoint is a Remote in `Modules/Sources/Networking/Remote/`, an action case in `Modules/Sources/Yosemite/Actions/`, and its handling in the matching store in `Modules/Sources/Yosemite/Stores/`.
- New code uses constructor injection with protocol types. `ServiceLocator` is for top-level bootstrapping and as a default argument value.
- Coordinators own navigation and their child coordinators, and contain no business logic.
- New view models use `@Observable` (test patterns in `Modules/Tests/AGENTS.md`). Existing `ObservableObject` view models expose state through `@Published` or Combine. View models must be testable without UI.

## Design System (StoreDesignSystem)

`Modules/Sources/StoreDesignSystem/` holds the Woo Mobile Design System: tokens in `Tokens/` and `Store*` components in `Components/<Name>/`. Its Figma source is the "Mobile Design System" file. The in-app gallery is Debug Panel → Design System (`WooCommerce/Classes/ViewRelated/DesignSystemDemo/`).

- New SwiftUI views use `Store*` components, `.storeTextStyle(_:)`, `Color.store*`, `StoreSpacing`, `StorePadding`, `StoreRadius` and `StoreIcon`, with no hardcoded sizes, colors or system fonts.
- A view is either legacy (`Color(.text)`, `.headline`, `.withColorStudio`) or design-system. Never mix the two.
- When you migrate existing UI, reuse its localized strings; make their constants `internal` if the new code needs them, and do not duplicate keys or values. While the legacy UI still ships, rerun the affected UI tests with the Design System feature flag on and off.
- A new component needs `Components/<Name>/Store<Name>.swift` with closed variant and tone types and tokens only, a demo view in `DesignSystemDemo/` registered in `DesignSystemDemoView`, `#Preview` blocks, and Swift Testing coverage in `Modules/Tests/StoreDesignSystemTests/`. Read the component spec through the Figma MCP first. Take the node link from the issue; if it has none, ask the user. Do not commit Figma links.

## Code comments

Comment only what the code cannot say: the reason for a non-obvious choice, an external constraint, or an edge case that is hard to infer. Do not restate names or types, and do not document every property or method.

## Git, PRs and release notes

- The main branch is `trunk`. Branches: `WOOMOB-XXXX-description` or `issue/XXXX-description`.
- Commit subjects start with a capitalized verb and have no period: `Fix product type filters issue`.
- Do not add `Co-Authored-By` lines, and do not say that AI or an AI tool wrote the code, in commits or PR descriptions.
- Create PRs with the `pr` skill. Non-draft PRs need a label and a milestone; the labels `milestone-not-required` and `status: feature-flagged` waive the milestone. Danger flags a non-test diff over 300 lines; keep it under that. One approval is required, and the author merges with a merge commit, not a squash.
- `RELEASE-NOTES.txt` entries look like `- [*] Short description [PR_URL]`. Use `[**]` or `[***]` for higher priority and `[Internal]` for changes users do not see.

## Checking a change in the app

- Simulator work that needs a logged-in store: the `auto-login` skill (live-store DEBUG login by default, WireMock when mocks are requested).
- The `verify` skill runs a flow on the simulator and captures UI evidence. The `snapshot` skill renders SwiftUI views to PNG for fast visual iteration.
