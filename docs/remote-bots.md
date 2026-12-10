# Remote Bots (MCP)

Remote bots let an off-server AI agent, MCP client, or daemon control a
dedicated server-side Minecraft player (`FolkPlayer`) over a loopback
Streamable HTTP **MCP** server powered by `mcport/mcp_core` (`native/remote_mcp.nim`).

Forge owns the player, physics, inventory, and vanilla survival interactions.
The unified Nim/Lua survival engine runs in-process on the server — giving
remote bots 100% parity with local companions (skills, SQLite FIFO task queue,
persistent JSON memory, sandboxed Lua, and embedded Minecraft 1.20.1 docs).

## Enable a dedicated remote bot

With the server stopped, place `wayfolk-remote.json` in the world's save
directory beside `level.dat`. Give each remote bot its own random token
(16–256 chars, e.g. `openssl rand -hex 32`):

```json
{
  "port": 25596,
  "bots": {
    "ScoutBot": "REPLACE_WITH_A_RANDOM_TOKEN"
  }
}
```

Use fresh, unowned Minecraft names and keep the file private (`chmod 600`).
With no `wayfolk-remote.json`, Wayfolk starts normally without the remote MCP
listener.

When configured at server startup, Wayfolk spawns each bot and binds on
loopback (`127.0.0.1:<port>`):

- **MCP endpoint:** `POST http://127.0.0.1:<port>/mcp`
- **Discovery guide:** `GET http://127.0.0.1:<port>/llms.txt` (public plain text; also served at `GET /llms.txt` on the Wayfolk voice HTTP server)
- **Authentication:** `Authorization: Bearer <bot-token>` on `POST /mcp` (the token uniquely selects which bot you control; browser `Origin` headers are rejected with `403`)
- **Protocol:** JSON-RPC 2.0, MCP protocol version `2025-06-18`

For an off-host controller, forward `POST /mcp` over an SSH tunnel or a TLS
reverse proxy with connection limits.

## MCP Handshake & Discovery

1. Read `GET /llms.txt` for a concise overview.
2. Send `POST /mcp` with `method: "initialize"` (`protocolVersion: "2025-06-18"`) — the response includes server `instructions`.
3. Send `POST /mcp` with `method: "notifications/initialized"` (returns HTTP `204 No Content`).
4. Inspect live JSON Schemas with `tools/list` and embedded Markdown docs with `resources/list` / `resources/read` (`wayfolk://docs/<topic>`).

## Available MCP Tools

| Tool | Purpose |
|---|---|
| `get_state` | Position, dimension, health, food, XP, inventory, survival/hostiles/sleep snapshot, active Nim task, queued tasks, async jobs, and chat inbox (`after` cursor + `lastMessageId`). |
| `check_chests` | Count items and labeled locations across ordinary loaded chests without opening or modifying them (no chest permissions/registration required). |
| `run_action` | Immediately start any unified Nim survival skill or primitive (`harvest_trees`, `mine_resource`, `craft_item`, `smelt_item`, `tend_crops`, `build_building`, `build_near`, `demolish`, `build_road`, `build_farm`, `base_upkeep`, `enchant_gear`, `light_portal`, `visit_nether`, `scout_nether`, `barter_piglins`, `hunt_blazes`, `hunt_endermen`, `open_end_portal`, `breed_animals`, `herd_animals`, `trade_villager`, `go_fishing`, `sail_boat`, `defend`, `recover_death`, `sleep_bed`, `goto`, `come`, `follow`, `stop`, `mine`, `place`, `chest_put`, `chest_take`). |
| `queue_action` | Append a follow-up step to the bot's persistent SQLite FIFO queue. |
| `cancel_all` | Stop the active task, clear the FIFO queue, and cancel background jobs. |
| `say` | Send a public chat message, or pass a player UUID in `recipient` for a private reply. |
| `get_memory` / `set_memory` | Read, update, or delete keys in the bot's persistent JSON memory. |
| `run_lua` | Evaluate a Lua snippet against the sandboxed `bot.*` API (plain returned tables auto-serialize to JSON), or pass `replace: true` to hot-replace `policy.lua`. |
| `read_docs` | Read full embedded Wayfolk & Minecraft 1.20.1 guides (`lua-api`, `remote-actions`, `enchanting`, `mobs-and-combat`, `nether-portals`, `playing-minecraft`, `biomes`, `aiming-and-moving-in-3d`) by `topic` or search by `query`. |

> **Tip:** Call `read_docs({ "topic": "lua-api" })` before calling `run_lua` or replacing `policy.lua` to get exact `bot.*` signatures, sandbox globals (`me`, `inventory`, `blocks.at` / `blocks.world_name`, `memory`), and `policy.lua` callbacks.

## Bundled CLI & Autonomous Daemon (`wayfolk-remote`)

Build and run the Nim MCP client from this repo:

```sh
nix develop -c ./gradlew buildRemoteController
export WAYFOLK_REMOTE_URL=http://127.0.0.1:25596/mcp
export WAYFOLK_REMOTE_TOKEN=<your-bot-token>

./build/wayfolk-remote tools
./build/wayfolk-remote docs lua-api
./build/wayfolk-remote state
./build/wayfolk-remote chests iron_ingot
./build/wayfolk-remote serve
```

`wayfolk-remote serve` runs an autonomous companion loop over MCP using the
configured OpenAI-compatible Responses endpoint (default Switchyard `local`,
override via `WAYFOLK_LLM_BASE_URL` / `WAYFOLK_LLM_MODEL`, e.g. `local-think`).

For a systemd user service, install `build/wayfolk-remote` to
`~/.local/libexec/wayfolk-remote`, copy `scripts/wayfolk-remote@.service` into
`~/.config/systemd/user/`, and place the bot's env vars in
`~/.config/wayfolk/remote-<name>.env` (`chmod 600`).
