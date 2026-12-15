# ContextA8C (Automattic internal context)

ContextA8C (`@automattic/mcp-context-a8c`) is an optional, per-user MCP server for Slack, P2s, Field Guide, Linear and GitHub Enterprise. Use it when internal context helps: fetch a `WOOMOB-XXXX` issue through `linear`, read internal Slack, P2 or Linear URLs, search P2s and Field Guide for earlier decisions, and check Android parity in `woocommerce/woocommerce-android` through `github`.

Load a provider first; it returns its tools and their parameters. Then execute a tool. Providers: `mgs` (broad search, preferred for search), `slack`, `wpcom` (specific P2 posts), `fieldguide`, `github` (github.com), `github-a8c` (GitHub Enterprise) and `linear`. Others depend on the user's connected accounts.

If the server is not configured, offer the setup, and run the `setup-context-a8c` skill yourself if the user accepts. Accounts are connected once on the ContextA8C page on MC.

When a call fails, tell the user the error and a fix they can do themselves. Do not ask them to run skills or slash commands.

- Permission denied: check that ContextA8C is enabled in the client and the accounts are connected on MC.
- Auth error: re-authorize that provider on MC.
- Invalid provider: retry the search with `mgs`.
- Tool or server not found: offer to run the setup.

Do not retry the same failing call more than once in a session. Do not block on ContextA8C: continue with the codebase and git history, or ask the user to paste the content.
