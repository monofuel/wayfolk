# wayfolk

A Minecraft mod that adds AI-controlled fake players to the world.

## Status

A fake player, `Wayfarer`, joins when a world starts and answers chat using an
LLM (Nemotron 3.5 Lightning on Azem by default). Its behavior is a Lua policy:
ask it to follow you, come over or wait, and it works out what you meant with
the local LLM and does it.

The policies can gather wood, build a house around the remembered chest and
crafting table, and start a wheat patch with seeds, a hoe and torches. Stalled
navigation surveys nearby terrain for a supported route, using up to three
dirt blocks to climb when walking alone cannot reach the destination. House
construction replaces snow as it builds, so snowfall does not stall clearing.

Policies live in `<gameDir>/wayfolk/lua/` (`lib.lua`, `skills.lua`, `build.lua`,
`policy.lua`) and reload after the complete bundle settles. The mod logic is a Nim
library (`native/`) loaded through genny's JNI backend.

Commands (op): `/wayfolk spawn <name>`, `/wayfolk despawn <name>`,
`/wayfolk list`, `/wayfolk stats`.

LLM config via env vars on the game process: `WAYFOLK_LLM_BASE_URL`,
`WAYFOLK_LLM_MODEL`, `WAYFOLK_LLM_API_KEY`, `WAYFOLK_LLM_REASONING`,
`WAYFOLK_DECIDE_MODEL`, `WAYFOLK_DECIDE_REASONING`, `WAYFOLK_LLM_TIMEOUT_SECONDS`
(Responses API reasoning effort, default `none`; HTTP timeout defaults to 30 seconds).

## Build

Requires `git submodule update --init`, `nim` on PATH, a sibling `../genny` checkout on the `java-jni`
branch, and a Nimby workspace in the parent directory:

```
cd .. && nimby create && cd wayfolk && nimby sync -g nimby.lock
```

```
nix develop -c ./gradlew build
```

The jar lands in `build/libs/`. With Minecraft stopped, copy it into the
`wayfolk` Prism instance's `minecraft/mods/` to play-test. Launch Prism with `nix run ../2026-modding`
and set the instance's Java to the path it prints; the game's JVM has to come
from the same nixpkgs pin as this flake.

Nim chat test against the LLM (no Minecraft):

```
nix develop -c nim r native/tests/test_chat.nim
```

Dev loop (hot reload): launch Prism with `WAYFOLK_DEV=1 nix run ../2026-modding`,
then edit Nim and run `nix develop -c ./gradlew buildNative`; the running game
reloads the library. Lua edits in `<gameDir>/wayfolk/lua/` reload on save.
Coding agents can drive the game through the dev API (`scripts/wf`, see
`AGENTS.md`).

Native builds land in `build/reload-v1/`. Each build gets an immutable library
named by its SHA-256 and an atomically published `current.json` manifest. Set
`WAYFOLK_DEV_NATIVE` to that manifest; the older `build/native/libwayfolk.so`
setting is also recognized by the updated loader. These builds stay away from
the legacy watcher until the updated Java/JNI jar is installed with Minecraft
stopped. Java, exported API, buffer layout or snapshot schema changes still
need a cold jar update.

Reloads prepare and validate before pausing bots. Native candidates run in a
separate JVM with a five-second deadline, including snapshot restoration.
That JVM uses a temporary standalone jar copied from class resources, so
Forge's virtual mod paths do not have to work as an ordinary Java classpath.
The loader checks the generated ABI fingerprint and retains the old library
until restoration succeeds. A failed activation rolls back to the retained
library. Nim and the HTTP workers remain inside Minecraft's JVM during play.

Lua reloads validate every folk against the same immutable four-file bundle,
sampled unchanged at least 500 ms apart. Bootstrap can read the world and
cloned memory; actions, model requests, queries and memory writes are forbidden.
Errors pass through a protected C adapter. Each state has a 16 MiB allocation
limit, each source file a 256 KiB limit, and each execution a shared 200,000
instruction / 50 ms budget. Coroutine budget resets cannot renew that deadline.
Lua finalizers are disabled because Lua runs them with instruction hooks disabled.
Persistent memory is limited to 64 KiB with bounded depth and node count.

House, wood and farm jobs use `jobs.register`, `jobs.start` and
`jobs.checkpoint`. Checkpoints retain the plan, phase, progress, pending intent
and confirmed temporary blocks and excavations. Resume reconstructs the job
and reconciles the world; it does not serialize a coroutine stack or infer
ownership from dirt. Existing `task(...)` scripts can finish naturally, but
reload is rejected if they cannot reach a safe checkpoint within ten seconds.
Pending human intent requests are replayed when Lua changes.

Queued model work pauses during reload. Active requests get five seconds to
finish; a busy worker rejects reload and resumes the old runtime. Workers are
never killed or unloaded while active, and game ticks never join network work.
Bot inputs are neutralized while paused; normal Minecraft physics continue.
Snapshots and memory writes run on the coordinator's IO thread using
fsync and atomic rename, retaining a previous good record. Failed persistence
aborts activation. The last two accepted native copies remain available for
rollback, and unchanged failed builds are suppressed until edited or explicitly
retried.

`wf reload native|lua` returns a request ID immediately. `wf status` includes
the reload phase, generations, build IDs, elapsed time and rejection reason;
`GET /reload/status` reports the transaction without waiting for game ticks.
Status and reload requests remain responsive while the world is paused.

Headless load check (boots a GameTest server, then exits):

```
nix develop -c ./gradlew runGameTestServer
```

## Targets

| | |
|---|---|
| Minecraft | 1.20.1 (first target; more versions later) |
| Loader | Forge first; Fabric planned |
| Dependencies | None. Runs standalone on top of the loader. |

## Testing

Developed and played in its own test modpack on a peaceful world, with no other
mods installed.

`nix develop -c ./gradlew check` runs 1,000 JNI lifecycle cycles, isolated JVM
Lua safety tests and native transaction/failure tests. `runGameTestServer`
runs 20 required tests, including native reload during house construction and
an owned tree pillar, Lua reload during planting, atomic multi-bot rejection and
persistence failure, alongside movement, mining, crafting and placement.
Native regressions include
`native/tests/test_lifecycle.nim`, `test_navigation.nim`, and `test_policy.nim`;
run them with `nix develop -c nim r <test path>`.
`native/tests/test_routes.nim` checks the terrain planner; game tests include
construction around the chest and bench on snow and planting a lit wheat patch.
`test_model_reload.nim` uses a local fake HTTP server for stalled requests,
queued work, errors and timeouts. `test_lua_reload.nim` runs 1,000 multi-bot
reload/checkpoint cycles. Both lifecycle tests can be run with
`--passC:-fsanitize=address --passL:-fsanitize=address` for allocation checks.
