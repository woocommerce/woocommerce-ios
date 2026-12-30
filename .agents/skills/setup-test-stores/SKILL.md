---
name: setup-test-stores
description: Provision a disposable Jurassic Ninja store for the Maestro smoke suite, connect Jetpack to the developer's own WordPress.com test account, create WooCommerce API keys, and write .maestro/.env.local. Use when Maestro setup is missing, when .env.local points at an expired store, or when a clean store is wanted.
user-invocable: true
allowed-tools: "Bash, Read, mcp__context-a8c__context-a8c-load-provider, mcp__context-a8c__context-a8c-execute-tool"
argument-hint: "[--fresh]"
---

# Set up a Maestro test store

Only the `jurassic-ninja` ContextA8C provider can create the site (setup: `.agents/rules/context-a8c.md`).
Everything after that is `.maestro/scripts/setup-jn-store.sh`, which a developer can also run by hand.
It waits for provisioning to finish, connects Jetpack, creates API keys, tops the store up to 100 products,
100 completed orders, one customer and a `maestro10` coupon, backs up the old `.maestro/.env.local` outside the
repository, and writes the new one.

Prerequisites: app credentials at `~/.a8c-secrets/woocommerce-ios@github.com@woocommerce/woo_app_credentials.json` (run
`rake dependencies` if missing), `expect` on PATH, and a WordPress.com **test** account with two-factor
authentication off, because the OAuth password grant cannot answer a 2FA challenge. Never use a personal or
production account: destructive flows publish and delete real data.

## Steps

1. **WordPress.com account.** If neither the environment nor `.maestro/.env.local` has
   `MAESTRO_WOO_LAB_WPCOM_EMAIL` and `MAESTRO_WOO_LAB_WPCOM_PASSWORD`, stop: ask the user to add those lines, or to run
   `.maestro/scripts/setup-jn-store.sh --site <domain>.jurassic.ninja` in their own terminal, where it prompts
   without echo. Never ask for the password in chat or pass it as an argument.

2. **Existing store.** Probe it without reading any credential into the conversation:

   ```bash
   ( set -a; . .maestro/.env.local; set +a
     curl -s -o /dev/null -w '%{http_code} %{content_type}' \
       -u "${MAESTRO_WOO_LAB_CONSUMER_KEY:-$MAESTRO_WOO_CONSUMER_KEY}:${MAESTRO_WOO_LAB_CONSUMER_SECRET:-$MAESTRO_WOO_CONSUMER_SECRET}" \
       "$MAESTRO_WOO_LAB_JETPACK_STORE_URL/wp-json/wc/v3/products?per_page=1" )
   ```

   `200` with `application/json` means it works (an expired site can answer 200 with HTML): report and stop unless `--fresh` was passed. JN sites expire after 7 days of inactivity.

3. **Provision two sites**: the lab store, and a no-Jetpack store for `no_jetpack` and `push_no_jetpack`.

   ```
   provision-site  features: {"woocommerce":"true","woocommerce-import-sample-data":"true","jetpack":"true"}
   provision-site  features: {"woocommerce":"true","jetpack":"false"}
   list-sites      domain: <domain>, include_passwords: true, include_config: true
   ```

   `JN_PASSWORD` in the config is both the wp-admin (user `demo`) and SSH password. Do not echo it.

4. **Configure**, passing passwords through the environment so they stay out of `ps`:

   ```bash
   JN_SSH_PASS='<lab JN_PASSWORD>' JN_NO_JETPACK_SSH_PASS='<no-Jetpack JN_PASSWORD>' \
     .maestro/scripts/setup-jn-store.sh --site <lab domain> --no-jetpack-site <no-Jetpack domain>
   ```

5. **Verify and report** the store URL and blog ID, with no credentials:

   ```bash
   .maestro/scripts/lint-env.py
   .maestro/scripts/doctor.sh --app "$APP" --include-tags products --exclude-tags "" --seed --device "$UDID"
   ```

   The tag scope is deliberate: `--profile full` also demands the negative-login fixtures
   (`MAESTRO_WOO_NOT_A_WOO_STORE_*`, `MAESTRO_WOO_WRONG_ACCOUNT_STORE_URL`), which are shared read-only sites
   filled in by hand, not by this skill.
