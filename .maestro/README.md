# WooCommerce iOS Maestro smoke tests

This simulator-only suite complements XCUITest/WireMock with a production-like
release signal against developer-supplied live WooCommerce test stores.
It never requires Android's store, POS mocks, a Linear issue, or a notification
channel. Flows launch the app with `-ui_testing`, which turns off analytics and
skips the privacy banner and login onboarding, and with `-AppleLocale en_US`
(unless the flow tests another locale), so dates and numbers use US formats
whatever the simulator region.

## Local setup

1. Install the repository toolchain pin (Maestro 2.9.0 on Java 21):

```bash
source .maestro/scripts/configure-toolchain.sh
```

Source the setup script from Bash or Zsh so its `JAVA_HOME` and `PATH` exports
remain active in the current shell.

The script selects an installed JDK 21, downloads the immutable Maestro 2.9.0
release archive into the workspace, verifies the SHA-256 in
`toolchain.properties`, and runs the checker.

2. Build or locate a Debug or Alpha/prototype `.app`.
3. Copy `env.example` to `.env.local` and fill it locally.
   WordPress.com-hosted not-Woo fixtures require the dedicated WP.com pair.

   The lab store can be provisioned instead of filled in by hand. See
   [Provisioning a lab store](#provisioning-a-lab-store) below.
4. Run the linter and side-effect-free doctor without printing values or
   booting a simulator:

```bash
.maestro/scripts/lint-env.py
.maestro/scripts/doctor.sh --app /path/to/WooCommerce.app --profile core
```

The runner derives `APP_ID` from the supplied app, prefers an already booted
compatible simulator, installs the app, generates a unique `SUITE_RUN_ID`, and
stores artifacts under `~/woocommerce-maestro-output/` by default. Before it
installs the app, it removes it and clears the simulator keychain, so each run
starts from a fresh install.
When exactly one built `WooCommerce.app` exists in the repository or Xcode
DerivedData, `--app` is optional; multiple candidates fail with an explicit list.

The selected simulator's first Preferred Language must be English (`en`, with
any region). The doctor and runner fail before app installation or Maestro
execution when another language is primary; they never change simulator
settings automatically. The side-effect-free doctor does not boot a simulator,
so boot the selected device before using it to validate language settings.

## Lab and shared stores

Each flow runs against the lab store unless it is tagged `store_shared`. Those
flows need what only the shared store has: a second store to switch to, Google
for WooCommerce, and the account of the site without WooCommerce. When a run includes both, the lab flows run first.
Before each store's flows, the runner signs the app out if it was last logged in
to a different store, in this run or an earlier one, so the next flow logs in
with this store's account. `--store lab|shared` runs every selected flow against
one store instead.

The runner refuses destructive flows against the shared store. Run them with
`--store lab`.

`no_jetpack.yaml` and `push_no_jetpack.yaml` log in to the site without Jetpack
(`MAESTRO_WOO_NO_JETPACK_*`) instead. They install Jetpack or connect that site to
WordPress.com, so before each attempt the runner removes both again over SSH.

## Provisioning a lab store

`.maestro/scripts/setup-jn-store.sh` turns a Jurassic Ninja site into the lab store:
it connects Jetpack to your own WordPress.com test account, creates WooCommerce REST
API keys, and writes the matching `.env.local` entries. Everything site-side runs over
SSH and wp-cli; only the two WordPress.com calls go over HTTP. No Jetpack partner
credentials are involved.

The quickest path is the `/setup-test-stores` skill, which creates the site through the
`jurassic-ninja` ContextA8C MCP and then runs the script. To do it by hand instead,
create a site at
`https://jurassic.ninja/create/?woocommerce&woocommerce-import-sample-data`, take the
admin password from the notice the site shows in `/wp-admin`, and run:

```bash
.maestro/scripts/setup-jn-store.sh --site your-site.jurassic.ninja
```

### Supplying the WordPress.com account

The first run needs a test account for Jetpack to connect to. Supply it either by filling
`MAESTRO_WOO_LAB_WPCOM_EMAIL` and `MAESTRO_WOO_LAB_WPCOM_PASSWORD` in `.env.local`
beforehand, or by letting the script prompt when you run it in a terminal. The script
reads the account's username itself and writes `MAESTRO_WOO_LAB_WPCOM_USERNAME`. Once the account
is in `.env.local`, later runs against new sites reuse it and need only `--site`.

Passwords are prompted rather than passed as flags, because command-line arguments are
written to shell history and are visible in `ps` output. When there is no terminal to
prompt on, as with an agent, supply them through the environment instead:

```bash
JN_SSH_PASS=… MAESTRO_WOO_LAB_WPCOM_EMAIL=… MAESTRO_WOO_LAB_WPCOM_PASSWORD=… \
  .maestro/scripts/setup-jn-store.sh --site your-site.jurassic.ninja
```

Run without a terminal and without credentials, the script exits immediately naming what
is missing rather than failing further in.

Requirements: `expect` (ships with macOS), app credentials at
`~/.a8c-secrets/woocommerce-ios@github.com@woocommerce/woo_app_credentials.json` (`rake dependencies`), and
a **WordPress.com test account with two-factor authentication disabled** — the OAuth
password grant cannot answer a 2FA challenge non-interactively. Use test accounts only.

### What a provisioned store covers

It ships with the WooCommerce sample products. The script tops it up to 100 products and
100 completed orders, and adds one customer and a `maestro10` coupon, so the order and
analytics flows run against it.
Pass `--no-jetpack-site` with a second Jurassic Ninja site created without Jetpack to add
the same products and orders to it and fill in `MAESTRO_WOO_NO_JETPACK_*` as well. The other negative-login fixtures
(`MAESTRO_WOO_NOT_A_WOO_STORE_*`, `MAESTRO_WOO_WRONG_ACCOUNT_STORE_URL`) are filled in by hand.

Jurassic Ninja sites expire after 7 days of inactivity. Re-run the script or the skill
against a new site when that happens; the WordPress.com account already in `.env.local`
is reused.

## Profiles

```bash
.maestro/scripts/run-smoke-tests.sh --plan --profile full
.maestro/scripts/run-smoke-tests.sh --profile core
.maestro/scripts/run-smoke-tests.sh --app /path/to/WooCommerce.app --profile core
.maestro/scripts/run-smoke-tests.sh --app /path/to/WooCommerce.app --profile full --device "iPhone 17" --pos-device "iPad Pro 13-inch (M5)"
.maestro/scripts/run-smoke-tests.sh --app /path/to/WooCommerce.app --profile pos --device "iPad Pro 13-inch (M5)"
```

- `core`: the `smoke_core` flows, quarantine excluded.
- `full`: every flow except the quarantined ones, for release smoke testing. The phone flows run on `--device`, then
  the POS flows run on the iPad passed with `--pos-device`, in the same run, so they never share the lab store at once.
  Without `--pos-device`, the runner picks an available iPad simulator.
- `pos`: the POS flows only, quarantine excluded, on an iPad.

`full` and `pos` seed their fixtures without `--seed`, because they include destructive flows. A selection without
destructive flows skips seeding. A selection of only POS flows under a phone profile runs on the iPad alone.

Run one flow or rerun failures:

```bash
.maestro/scripts/run-smoke-tests.sh --app /path/to/WooCommerce.app .maestro/flows/dashboard_stats.yaml
.maestro/scripts/run-smoke-tests.sh --app /path/to/WooCommerce.app --profile full --rerun-failed ~/woocommerce-maestro-output/SUITE-.../report.xml
```

A rerun needs the same profile and options as the run it repeats. The HTML
report prints that command.

Each failed non-destructive flow is retried once. A pass on retry is reported as
a passing flaky result: the runner exits successfully, the failed first attempt
stays in JUnit and reports, and the flow remains selectable through
`--rerun-failed`. Destructive mutation failures
remain failed and proceed to cleanup without a blind retry. The final directory contains combined JUnit,
HTML with direct artifact links and a faithful rerun command, per-attempt logs,
screenshots, hierarchy/debug evidence, and a redacted JSON summary with final
status and durations. Credential values are passed in a minimal subprocess
environment and are never written to the summary or echoed in commands.

## State and destructive data

Login failures run before successful login. Non-login flows reuse the session
through `ensure_logged_in`; flows requiring a genuinely fresh account state
also clear Keychain. Created entities include `SUITE_RUN_ID` wherever the UI
allows and later mutations target only that run-owned data. Leftovers on the
configured destructive store are not accepted: a destructive runtime selection
requires `--seed`, which initializes a cleanup journal before UI mutation,
discovers only products/orders carrying the exact `SUITE_RUN_ID`, and records
each successful REST deletion. If cleanup stops part way, `run-manifest.json`
in the run's output folder still lists every entity it did not delete. An
uploaded image that cannot be deleted is reported as a warning and does not
fail cleanup. Seeding
needs the store's REST keys, plus the site admin username and
application password that cleanup uses to delete uploaded images. The runner
checks them before any flow runs. Seeding also creates a product named
`Maestro POS <run id>`, which the POS cash payment flow sells so cleanup can
find its order.

POS runs require a real-eligible store/account and an iPad simulator. No profile
turns an ineligible device or store into a passing no-op.

The lab store used by `full` must be eligible for Inbox and card readers, and
the shared store for Google for WooCommerce. The P2 lists all of them as
required hub coverage, so an absent `menu-inbox`, `menu-google-ads` or
`card-reader-manuals` fails the extended flow instead of being reported as a
feature-gated skip.

Validate traceability and static files with:

```bash
python3 .maestro/scripts/check-smoke-coverage.py
python3 -m unittest discover .maestro/scripts/tests
for script in .maestro/scripts/*.sh; do bash -n "$script"; done
```
