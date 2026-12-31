# AI dev and testing tools

AI tools and testing helpers for WooCommerce iOS development. When you add, change or remove a tool, update its entry in the same PR. Skill descriptions belong in `SKILL.md`.

Availability: `Repo` ships with the checkout (build and runtime prerequisites still apply), `MCP` needs a configured and connected server, and `CI` runs in GitHub or Buildkite with team credentials. If an MCP tool is unavailable or unauthorized, say so and use the listed fallback.

## Skills

Repository skills live in [`.agents/skills/`](../.agents/skills/). Each `SKILL.md` defines its purpose and trigger. `woo-ai-smoke` is manual-only, so agents do not start it on their own. Run `/woo-ai-smoke` (Claude Code) or `$woo-ai-smoke` (Codex).

The [Swift 6 migration skill](../.agents/skills/woo-ios-swift-6-migration/SKILL.md) uses the [warning counter](../Scripts/StrictConcurrency/count-warnings.sh), which removes its temporary DerivedData on exit and keeps caller-supplied directories.

## Agents

Subagent definitions live in `.agents/agents/`. Clients without native subagent support can read the definition and pass it to a delegated task.

| Name | What it does | When to use | Example | Owner | Availability |
|---|---|---|---|---|---|
| [`code-reviewer`](../.agents/agents/code-reviewer/code-reviewer.md) | Reviews changes against iOS conventions | Reviewing a diff or PR | "Use the code-reviewer agent on this diff" | Woo Mobile | Repo |
| [`debugger`](../.agents/agents/debugger/debugger.md) | Diagnoses build and test failures | A failure has an unclear cause | "Use the debugger agent on this test failure" | Woo Mobile | Repo. Uses `/build` and `/test` for execution and diagnostic logs |
| [`test-writer`](../.agents/agents/test-writer/test-writer.md) | Writes tests using the repository conventions | Adding unit test coverage | "Use the test-writer agent for this ViewModel" | Woo Mobile | Repo |

## Testing helpers

| Name | What it does | When to use | Example | Owner | Availability |
|---|---|---|---|---|---|
| [Auto-login](../.agents/skills/auto-login/SKILL.md) | Logs a DEBUG app into a live store or explicit WireMock fixtures | Simulator checks that need a logged-in store | "Log in to a test store on the simulator" or "auto-login with mocks" | Woo Mobile | Repo. Signed DEBUG build with its runtime frameworks; authorized store access or mock server. Read the skill before using its launch script |
| [Unit tests](../.agents/skills/test/SKILL.md) | Runs full or targeted unit tests and records pass/fail evidence | Verifying code changes or diagnosing test failures | `/test WooCommerceTests/PostSiteCredentialLoginCheckerTests` | Woo Mobile | Repo. Bootstrapped Ruby dependencies and an available simulator; use the simulator skill to select a device |
| [Local unit tests](../Scripts/AgentTools/suite.py) | Runs tests on Mac Catalyst and compares failures by suite and test name | Checking a fix against an earlier revision with the same tests and helpers | [Run test files](../Scripts/AgentTools/README.md#run-test-files) | Woo Mobile | Repo. Python 3.9+, Xcode and resolved Swift packages |
| [Local change checks](../Scripts/AgentTools/preflight.py) | Reports common mistakes in Swift changes | Reviewing a diff | `/usr/bin/python3 Scripts/AgentTools/preflight.py --base origin/trunk` | Woo Mobile | Repo. Python 3.9+, Git and Xcode |
| [Checkout event orders](../Modules/Tests/PointOfSaleTests/Checkout/CheckoutEventOrderTests.swift) | Finds the shortest sequence that breaks a checkout rule | POS cart, order or payment changes | `CheckoutEventOrderTests` | Woo Mobile | Local runner or Xcode |
| [Simulator finder](../Scripts/find-simulator.sh) | Finds a booted simulator or boots an available one | Selecting a device for testing | `bash Scripts/find-simulator.sh ipad` | Woo Mobile | Repo. Xcode and an installed simulator runtime |
| [WireMock scripts](../API-Mocks/README.md) | Starts and stops the local API fixture server | UI tests or checks using mocked responses | `./API-Mocks/scripts/start.sh` | Woo Mobile | Repo. Java; follow the mocks skill for setup |
| [Maestro smoke suite](../.maestro/README.md) | Runs repeatable simulator flows against live test stores, including dashboard customization coverage, and writes reports | Checking core app flows or rerunning failures | `.maestro/scripts/run-smoke-tests.sh --plan --profile core` | Woo Mobile | Repo. Pinned toolchain, built app, English simulator, and authorized test-store configuration; see linked setup |
| [Maestro doctor](../.maestro/scripts/doctor.sh) and [environment linter](../.maestro/scripts/lint-env.py) | Checks the app, device, and local store configuration before a smoke run | Finding missing setup before installing or launching the app | `.maestro/scripts/doctor.sh --app /path/to/WooCommerce.app --profile core` | Woo Mobile | Repo. See [local setup](../.maestro/README.md#local-setup); checks do not boot a simulator or print credential values |
| [Maestro lab-store setup](../.maestro/scripts/setup-jn-store.sh) | Prepares a Jurassic Ninja store and local configuration for the smoke suite | Setting up or replacing a disposable lab store | `.maestro/scripts/setup-jn-store.sh --site your-site.jurassic.ninja` | Woo Mobile | Repo. Authorized site and SSH access, WordPress.com test account, and local app credentials; see [provisioning](../.maestro/README.md#provisioning-a-lab-store) |
| [UI navigation references](../.agents/references/screen-identifiers.md) and [feature map](../.agents/references/feature-map.json) | Maps screens and changed files to verification flows | Planning simulator checks | Used by the verify skill | Woo Mobile | Repo. Follow the [verify skill](../.agents/skills/verify/SKILL.md) for device setup |
| UI-test screen objects: [2FA](../Modules/Sources/UITestsFoundation/Screens/Login/TwoFAScreen.swift), [POS](../Modules/Sources/UITestsFoundation/Screens/POS/POSScreen.swift) and [card reader manuals](../Modules/Sources/UITestsFoundation/Screens/Payments/CardReaderManualsScreen.swift) | Drive and check app screens in UI tests. The 2FA helper submits once and waits for My Store. The POS helper follows custom amount Amount, Details and Name steps and waits for final submission to be tappable. The card reader manuals helper waits once for the manual text as a static text or a text view | Writing or fixing a UI test | Used by `WooCommerceUITests` | Woo Mobile | Repo. Local mock server (`rake mocks`) and the `WooCommerceUITests` scheme; see the [UI tests README](../WooCommerce/WooCommerceUITests/README.md) |
| [App Store screenshots](../.agents/skills/app-store-screenshots/SKILL.md) | Captures and reviews locally; uploads to a draft when requested | Capture, recapture or screenshot upload | `/app-store-screenshots` | Woo Mobile | Repo. Uses the existing screenshot UI tests and Fastlane lanes |
| [Fake receipt printer](../Modules/Sources/Hardware/Printer/FakePrinterDiscoveryService.swift) | Replaces the Star printer with scripted discovery, connect and print outcomes and printer status, and logs each receipt's text | Trying POS receipt printing without a printer, simulator included | Launch with `-fake-receipt-printer several-printers` (scenarios: `no-printers`, `one-printer`, `several-printers`, `connect-fails`, `paper-empty`, `cover-open`, `offline`, `print-fails`, `status-changes`) | Woo Mobile | Repo. DEBUG builds only; scripted failures happen once per launch |
| [View snapshots](../.agents/skills/snapshot/SKILL.md) | Renders SwiftUI states for design comparison | Layout and styling iteration | `/snapshot <view-name>` | Woo Mobile | Repo. Compatible SnapshotTesting dependency and simulator; follow the skill for temporary fixtures and capture paths |

## MCP servers

| Name | What it does | When to use | Example | Owner | Availability |
|---|---|---|---|---|---|
| [`mobile-mcp`](../.mcp.json) | Reads UI elements, takes screenshots, and interacts with the simulator | Driving the app during agent verification | Used by the verify and auto-login skills | mobile-next, third party | MCP. Project config for compatible clients; Node.js and simulator device helper. See [setup](../.agents/skills/verify/SKILL.md). Fallback: `xcrun simctl` for lifecycle/screenshots and manual UI checks |
| [ContextA8C](../.agents/rules/context-a8c.md) | Reads Linear, Slack, P2, and GitHub context; loads optional providers | Investigating an issue or discovering a test-site provider | "Read WOOMOB-4290" | Automattic | MCP. Optional per-user setup and connected accounts; not in project `.mcp.json`. Fallback: available GitHub tools/CLI for public resources; ask for internal content |

## CI automation

| Name | What it does | When to use | Example | Owner | Availability |
|---|---|---|---|---|---|
| [Claude Review Recommendation](../.github/workflows/claude-review-recommendation.yml) | Runs the shared reviewer recommendation workflow | PR opened or updated | Automatic | Woo Mobile | CI |
| [Claude Build Analysis](../.buildkite/claude-analysis.yml) | Explains failed builds and comments on the PR | A Buildkite build fails | Automatic | Woo Mobile | CI |

## Configuration

| Name | What it does | When to use | Example | Owner | Availability |
|---|---|---|---|---|---|
| [Module test guide](../Modules/Tests/AGENTS.md) | Shared test conventions and async patterns | Writing or updating module tests | Read before editing module tests | Woo Mobile | Repo |
| [`AGENTS.md`](../AGENTS.md) | Shared repository instructions, including Design System migration localization and dual-path UI test rules | Changing repository agent guidance | Edit the shared instructions | Woo Mobile | Repo |
| [`.claude/settings.json`](../.claude/settings.json) | Team Claude Code command permissions | Changing permitted local commands | Update `permissions.allow` or `permissions.deny` | Woo Mobile | Repo. Claude Code |
| [`.agents/rules/`](../.agents/rules/) | Topic rules: Swift style, testing, localization, analytics, remote config, Core Data, [POS](../.agents/rules/pos.md), [POS Security and PINs](pos-roles.md), [verification output and cleanup](../.agents/rules/verification.md), ContextA8C | Looking up detailed repository conventions | Read the rule relevant to the task | Woo Mobile | Repo. Claude Code loads them automatically (path-scoped rules on matching files); `AGENTS.md` lists them for other clients |
