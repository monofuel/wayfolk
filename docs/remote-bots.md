# Remote bots

Remote Bots V1 lets a separate controller direct a dedicated Wayfolk player.
Forge continues to own the player, inventory, movement and survival actions.
The controller owns its goals, model, conversation history and planning. A
human can join with an ordinary Minecraft client.

## Enable a dedicated bot

With the server stopped, put `wayfolk-remote.json` in the world's save
directory beside `level.dat`. Give each dedicated bot its own random token.
For example, generate one with `openssl rand -hex 32` and substitute it below.

```json
{
  "port": 8787,
  "bots": {
    "RemoteForester": "REPLACE_WITH_A_RANDOM_TOKEN"
  }
}
```

Use fresh, unowned Minecraft names and keep the file private. With no file,
Wayfolk starts normally without the endpoint. The listener binds to the JVM's
loopback address. Use `http://[::1]:8787` for `WAYFOLK_REMOTE_URL` if the listener
uses IPv6 loopback.
For a separate controller host, use a loopback tunnel or a TLS reverse proxy
with request and connection limits. The proxy only needs to route `/v1/bots/`.
Direct Minecraft gameplay still uses the normal server connection.

Set up the bot's working area as you would for a companion. The wood skill
looks for tagged shared **Wood** and **Tools** chests, a usable axe and plain
saplings for replanting. It finds reachable natural trees, uses ordinary
survival actions and reports the observed delivery. A protected tree,
unreachable route, missing supplies or full storage can block the job.

## Continuous controller

```sh
nix develop -c ./gradlew buildRemoteController
export WAYFOLK_REMOTE_BOT=RemoteForester
export WAYFOLK_REMOTE_URL=http://127.0.0.1:8787
# Set WAYFOLK_REMOTE_TOKEN to this bot's token privately.
install -d -m 700 "$HOME/.local/state/wayfolk"
build/wayfolk-remote serve "$HOME/.local/state/wayfolk/forester.json"
```

Run one process per bot and keep its state directory private. Restart the
process with the same state path. Send SIGTERM or stop its supervising service
to shut the controller down. A submitted job can continue on the Minecraft
server while the controller is offline. A restarted controller checks the
original receipt and only retries the same ID within the original session.
An interrupted server session without a result needs operator reconciliation.
The first connection establishes an inbox cursor. Later connections in the
same server session pick up newer messages still in the buffer.

For a systemd user service, install the built binary at
`~/.local/libexec/wayfolk-remote` and copy
`scripts/wayfolk-remote@.service` into `~/.config/systemd/user/`. Create
`~/.config/wayfolk/remote-RemoteForester.env` with mode 0600 and put the
three `WAYFOLK_REMOTE_*` settings there. Use `systemctl --user
daemon-reload`, then `systemctl --user enable --now
wayfolk-remote@RemoteForester.service`. Use the same unit name with
`status` or `stop`. The systemd journal reports connection, job outcome
and retry state. Keep the state directory and model traces private.

The service answers addressed public chat and private Minecraft whispers
through the shared chat worker. Recent conversation lives in its state
directory, with private replies keyed to their recipient. Chat and decisions
use the same [model settings](model-routing-and-traces.md) as Wayfarer.
The initial controller accepts ordinary crafting and the V1 wood delivery
request. Crafting uses the shared recipe planner and ordinary storage
delivery. Say `stop`, `stay` or `cancel` to cancel an active job you
requested. The server retains unresolved physical custody for recovery.
Dedicated public actors are supported by the current configuration. Owner
assignment, delegation, explicitly taught facts, additional skills and
routine upkeep are tracked under the RemoteWayfarer parity work.

## One-shot controller

```sh
nix develop -c build/wayfolk-remote goal forester.json \
  "Gather eight spruce logs and put them in Wood storage"
```

The controller uses the same structured decision client and
[model configuration](model-routing-and-traces.md) as local Wayfolk.
Its V1 natural-language example supports one named vanilla log species,
quantity and Wood delivery. A different goal needs a supported Lua plan or
additional skills. `observe` reads the bot's position and recent
`@RemoteForester ...` public messages. `message STATE MESSAGE_ID` interprets
one of those messages. `script STATE PLAN.lua` submits your own Lua.

Keep each state file. It records the original goal, exact Lua and request ID
outside Minecraft. Use `resume STATE` after a connection loss and
`cancel STATE` to stop the active job. A resumed controller uses the same
ID and source without another model decision. It can be stopped independently
while a job continues on the server.

## Protocol

All calls use `Authorization: Bearer <token>`. Each token controls one bot.
Responses are JSON with `version: 1` and a `state`.

| Method and path | Result |
|---|---|
| `GET /v1/bots/{bot}` | Online status, position, dimension and bounded addressed public messages |
| `GET /v1/bots/{bot}?inbox=1` | Controller session and recent addressed messages with authenticated sender and reply route |
| `PUT /v1/bots/{bot}/jobs/{id}` | Submit a UTF-8 Lua script, or retrieve the existing result for the same ID and source |
| `GET /v1/bots/{bot}/jobs/{id}` | Read queued, running or terminal state and completed skill receipts |
| `DELETE /v1/bots/{bot}/jobs/{id}` | Request cancellation and read the current state |

Use 32 lowercase hexadecimal characters for a job ID. One job per bot can
be active at a time. Reusing an ID with different source returns HTTP 409.
The server records admission before execution and retains terminal receipts
across controller reconnects and server restarts. After a server interruption,
an admitted job without a durable outcome reads as `interrupted`. The server
keeps any saved work for inspection and never starts that ID again on the
strength of a network retry. A receipt and a Minecraft world save are separate
writes, so reconcile the world before taking new action after a crash.

For an addressed interaction, include `X-Wayfolk-Event: session:id` when
submitting the job. The server binds the job to that message and chooses the
reply route from it. Each message can admit one job. Legacy unbound scripts
can still send public chat.

Each script can use Lua functions, loops and conditions around up to eight
skill or observation calls. Minecraft advances each skill locally on ticks.
The call returns a receipt containing `ok`, any confirmed effects and a reason
when available. The script can inspect that receipt and choose its next call
inside the same job. Returning `false, reason` marks the job blocked.
Returning `true` explicitly accepts the outcome. With no return value the
job succeeds only if all calls succeeded.

```lua
local function deliver(species, logs)
  local before = observe()
  if not before.inventoryKnown then
    return false, "Couldn't check my carried stock."
  end
  local stored = gather_wood(species, logs, "wood")
  if not stored.ok or stored.count ~= logs then
    return false, stored.reason or "Wood delivery is incomplete."
  end
  return say("The Wood chest has the requested logs.").ok
end

return deliver("spruce", 8)
```

- `gather_wood(species, count, "wood")` delivers 1–64 collected logs of a
  supported species to known shared Wood storage. It preserves pre-existing
  carried stock and may retain extra logs from completing a whole tree.
- `craft(item, count)` makes the exact quantity of an ordinary item and
  reports how many reached the shared destination for that item category.
- `walk_to(x, y, z)` uses shared navigation for a local leg of up to 24 blocks
  horizontally and 12 vertically. Arrival requires grounded feet at the target
  height.
- `say(text)` queues one short line as the bot. It goes to the source
  recipient for a private addressed job. Chat is rate limited.
- `observe()` returns the bot's position, ground state, health, visible
  crosshair hit when present, and its own carried stacks when observed. Each
  stack has an item, count, slot and custom flag when known. It exposes no
  unrelated inventories or hidden blocks.

The script VM has an instruction, time, source and memory budget. It cannot
access the server's Lua policy, filesystem, network, player memories or game
commands. Between calls, the server re-evaluates the script using recorded
receipts. Only its next validated call can affect Minecraft. A program that
changes a recorded call stops with a blocker. Remote jobs use the mod's existing ownership, terrain,
survival and custody checks. Cancellation stops new domain actions and tries
to settle already-owned recovery state. If an unfinished tree or ambiguous
transfer remains, the next job is held until that custody is reconciled.

V1 uses Wayfolk's existing 16-bot bridge limit, shared with local companions.
It has no measured 100-bot capacity.

## Headless verification

```sh
scripts/test-bots unit
WAYFOLK_ALLOW_FORGE=1 scripts/test-bots forge
WAYFOLK_LLM_BASE_URL="$SWITCHYARD_URL" WAYFOLK_LLM_MODEL=local scripts/test-bots model
```

The deterministic Forge suite covers public replies, private reply isolation,
private conversation across controller restart, and physical crafting
delivery. It also covers adaptive in-world Lua, the running wood-job
disconnect, same-ID reconnect and an exact storage receipt from harvesting.
The model suite sends ordinary player interactions through a real controller
and the configured `local` route. Its current gameplay assertion is one
crafting bench from a standing tree with no starting tools or timber.

Gitea Actions runs the unit suite on pushes. Forge integration and model
end-to-end runs are selected separately. The model workflow requires a runner
that can reach the repository's configured Switchyard endpoint. Reports include
test outcomes and elapsed time. CI runs independently of local development.
