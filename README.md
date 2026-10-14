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

Ask Wayfarer to maintain the shared base to create categorized storage inside
her house, label chests, harvest and replant wheat, and maintain supplies and
tools. She retains her working kit and stores surplus items using bounded
transfers. Background decisions use 3.5 Lightning asynchronously and choose
from available chores, stopping gathering when the configured targets are met.
Asking her to make more torches queues a remembered request, interrupts
background work at a safe checkpoint, crafts from shared ingredients (including
charcoal when needed), reports the destination, and resumes background work.
The planner can add a communal workshop and a storage shed from small
blueprints. A bounded settlement registry keeps each building's purpose,
footprint, entrance and progress separate from the original house. Site surveys
preserve known homes and farmland and refuse occupied or unsupported ground;
construction resumes by checking the actual shell and furniture. Recessed wooden slab
paths connect remembered entrances and the farm. Compact route plans preserve
progress through reload, reuse earlier paths, avoid houses and farmland, and
finish only after the bot walks the route. The settlement registry can also
observe an existing human house without replacing the bot's own house plan.
For new connections, asynchronous decisions choose between wooden slab paths and
dirt paths when soil is available. Dirt paths use a shovel, clear snow only at
the target tile and retain existing plank and natural stone sections. Both
surfaces are checked and walked before completion. Existing paths keep their
recorded materials. Raised plank roads can be renovated in place: replace ground
with bottom slabs, remove the old raised tiles and walk the finished route.
Floor replacement requires dry support with no adjacent fluid; owned openings
retain the intended slab material through recovery. Bottom slabs keep snow from
accumulating. Spaced fence torch posts light paths without blocking the route.

The storage shed includes a labeled double Drop Off chest. Background upkeep
sorts recognized exploration loot from both halves into shared storage, leaves
unrecognized items in the input chest and reports full or unavailable destinations.
Supplied raw iron, copper and gold, including their ore blocks, are smelted in
batches of at most eight and stored as ingots. Input, fueling and output receipts
survive reload; other furnace jobs are preserved. Supply targets drive crafting.
When furnace materials are missing, the planner can gather a small amount of
exposed stone near the base with a pickaxe. It reserves dirt filler, protects
buildings, roads and crops, and restores each mined floor tile before continuing.
The communal workshop's furnace site is reused for torch production.
Construction can use owned temporary plank scaffolds when dirt is unavailable,
then recover those blocks. Permanent walls and road tiles remain separate from
scaffold ownership.

Policies live in `<gameDir>/wayfolk/lua/` (`lib.lua`, `skills.lua`, `build.lua`,
`policy.lua`) and reload after the complete bundle settles. The mod logic is a Nim
library (`native/`) loaded through genny's JNI backend.

Commands (op): `/wayfolk spawn <name>`, `/wayfolk despawn <name>`,
`/wayfolk list`, `/wayfolk stats`.

LLM config via env vars on the game process: `WAYFOLK_LLM_BASE_URL`,
`WAYFOLK_LLM_MODEL`, `WAYFOLK_LLM_API_KEY`, `WAYFOLK_LLM_REASONING`,
`WAYFOLK_DECIDE_MODEL`, `WAYFOLK_ROAD_MODEL`, `WAYFOLK_DECIDE_REASONING`, `WAYFOLK_LLM_TIMEOUT_SECONDS`
(Responses API reasoning effort, default `none`; HTTP timeout defaults to 30 seconds).
All LLM calls use `openai_leap`. Bot inference currently uses only Azem at
`http://10.11.2.22:1234/v1`. Nemotron 3.5 Lightning handles chat, human requests
and homestead planning. Kev 4B Q8 (`kev-4b`) handles road surfaces through
`createSystemOne` in `openai_leap` 16.0.0. There is no localhost/high-steel or
other provider fallback. `WAYFOLK_DECIDE_MODEL` selects general decisions and
`WAYFOLK_ROAD_MODEL` selects road decisions. Kev uses `/v1/systemone`; Lightning
uses chat-completion structured output. Kev has not passed the current
intent regression, so Lightning remains the default for that menu.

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
runs 50 required tests, including native reload during house construction and
an owned tree pillar, Lua reload during planting, atomic multi-bot rejection and
persistence failure, alongside movement, mining, crafting and placement.
Native regressions include
`native/tests/test_lifecycle.nim`, `test_navigation.nim`, and `test_policy.nim`;
run them with `nix develop -c nim r <test path>`.
`native/tests/test_routes.nim` checks the terrain planner; game tests include
construction around the chest and bench on snow, planting and maintaining a
lit wheat patch, crafting/labeling/sorting storage, charcoal smelting across
reload, and queued requests that resume their background job. Pending chat
replay and request snapshots are covered by `native/tests/test_requests.nim`.
Workshop tests start both inside and outside the site, verify construction and
furnishing across native reload, conserve materials, and preserve the original
house registry. A separate site test refuses overlap and existing structures.
Stock queries inspect nearby containers without requiring a walk to them;
empty or zero-quantity withdrawals do not send the bot on an unnecessary trip.
Farm maintenance also tills and plants an empty cell beyond an immature crop.
The route regression starts just outside a house wall at the stopping boundary
and reaches and labels an interior chest without breaking the wall.
Road tests extend a network across reload, conserve materials, preserve mature
wheat and walk each connection. Existing-building surveys accept verified
bordering roads, and a separate check observes the human's house and doorway.
Snow placement tests replace a thin layer without mining and clear stacked
layers only at the target, without placing stray boards or spending extra wood.
A dirt-path test crosses a legacy boardwalk, clears stacked snow, preserves a
stone section and walks the finished route across native reload. Navigation
regressions cover dirt-path height without weakening the cliff guard.
Food-storage transfers also start on a raised road outside a house, find the
doorway and deposit the harvest without breaking walls or road tiles.
Surface-stone tests gather and restore ground on stacked snow across native
reload, conserve materials and refuse mining without filler. Workshop resumption
also reuses its furnace site beside mixed road surfaces.
Another workshop test starts without dirt, reloads on an owned plank scaffold
and verifies construction and exact material recovery.
Road checks verify recessed bottom slabs, snow resistance, conversion of raised
legacy roads and fence torch posts across reload. A double-chest check verifies
joining, readable labeling, sorting from slots in both halves, preserving an
unknown item and continuing after reload. Supplied-metal smelting conserves
eight raw iron through fuel loading, ingot storage and native reload.
Navigation checks cover stacked snow and steps between bottom slabs. Torch posts
replace ferns and clear tall vegetation at the placement cell. Smelting reuses
already-loaded furnace fuel without consuming spare wood.
`check` includes `native/tests/test_systemone.nim`, which verifies typed decision
requests, model routing, queued work during quiescence, malformed answer
containment and timeouts. `test_decide.nim` checks human intents through Lightning
and both road surfaces through Kev against Azem.
`test_model_reload.nim` uses a local fake HTTP server for stalled requests,
queued work, errors and timeouts. `test_lua_reload.nim` runs 1,000 multi-bot
reload/checkpoint cycles. Both lifecycle tests can be run with
`--passC:-fsanitize=address --passL:-fsanitize=address` for allocation checks.
