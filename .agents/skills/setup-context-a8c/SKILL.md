---
name: setup-context-a8c
description: Set up the ContextA8C MCP server for accessing Automattic internal resources (Slack, Linear, P2s, GitHub Enterprise, etc.)
user-invocable: true
allowed-tools: "Bash, Read"
---

Ask the user which client they are running (Claude Code, Claude Desktop, Cursor, VS Code or another MCP client) and wait for the answer. Registration is per client and the wrong one fails silently, for example `claude mcp add` registers only Claude Code. An installed `claude` binary does not show which client is running.

ContextA8C needs `npx` (Node.js 18 or later). If `npx --version` fails, tell the user to install Node.js and stop.

Register it for the chosen client:
- **Claude Code**: `bash .agents/skills/setup-context-a8c/setup-for-claude-code.sh`
- **Claude Desktop**: the user does this. On the ContextA8C setup page on MC (search "ContextA8C"), they select Claude Desktop, download the MCPB bundle and double-click it. On a Node version error, they install Node from nodejs.org, restart Claude Desktop and open the bundle again.
- **Cursor** (`.cursor/mcp.json`), **VS Code** (`.vscode/mcp.json`) or another client: add this to its MCP settings:
  ```json
  {
    "mcpServers": {
      "context-a8c": {
        "command": "npx",
        "args": ["-y", "@automattic/mcp-context-a8c"]
      }
    }
  }
  ```

Then the user connects accounts once per provider on the ContextA8C setup page on MC (Slack, Linear, WordPress.com, GitHub and others; some use OAuth, some are toggles). Wait for them to confirm, and tell them to quit and relaunch the client fully, not just start a new session, so the server loads.
