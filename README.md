# wayfolk

A Minecraft mod that adds AI-controlled fake players to the world.

## Status

A fake player, `Wayfarer`, joins when a world starts and answers chat using an
LLM (Azem's Nemotron 3.5 Lightning through Switchyard's local route by default). Its behavior is a Lua policy:
ask it to follow you, come over or wait, and it works out what you meant with
the local LLM and does it.

Private messages through `/tell`, `/msg` and `/w` reach the addressed bot.
Replies and queued-task updates stay with their original recipient. Private
history is separate from public and other-player conversations, and a player
leaving never turns a private reply into a public broadcast. Bot speech uses
normal-looking system messages compatible with secure multiplayer chat.

You can explicitly teach Wayfarer facts, ask her to recall them later, correct
them or ask her to forget them. For example: “Remember that the visitor meeting
point is the west workshop door.” Memories survive reloads and server restarts.
Facts taught publicly are shared; facts taught in private messages stay private
to that player. Only their owner can correct or forget them.

Exposed-ore requests use live ore/tool metadata and real survival digging,
pickup and shared delivery at a taught or explicitly stated Overworld site.
Starting inventory and old ground stock are kept separate from newly mined
yield across reloads. The initial mining skill surveys a bounded area; it does
not tunnel or explore for deep ore. Missing tools, unsafe blocks or incomplete
observations leave the request unfinished with its receipts.

On an authenticated server, each player automatically gets a persistent bot
when joining. Reconnecting keeps the same bot, including its name, inventory
and memories. Its owner decides which other players may give it tasks.
Players can also talk to their bot by voice from a browser, paired with
an in-game command; see [docs/voice.md](docs/voice.md).

Ask “Put on our stored armor and get your weapon and food ready” to retrieve
and equip healthy shared iron armor and survival supplies. Preparation batches
the missing pieces at each chest and preserves carried items across reloads.
The bot can eat, use a healthy weapon and reposition or retreat from observed
hostile mobs while ordinary requests remain interruptible. Self-defense is
still bounded: surviving an isolated group does not establish safe expeditions
or protection for an exposed player.

Teach a named crafting routine with a request such as “Learn workshop kit:
one chest, one furnace and one stone pickaxe.” Wayfarer performs the first run
and learns it after delivering every item. Later, ask her to run workshop kit
again. Routines survive restarts and check current recipes, supplies, stations
and storage on every run. They retain verified output specifications rather than
generated Lua or old world coordinates.

Ask the bot to choose a new name, or assign one with “Call yourself Maple.”
The chosen name appears in chat, player listings and `/tell`, and survives
restarts while preserving inventory, memories and work. Names use Minecraft's
1-16 letters, numbers or underscores and cannot take a human player's name.

The policies can gather wood, build a house around the remembered chest and
crafting table, and start a wheat patch with seeds, a hoe and torches. Stalled
navigation surveys nearby terrain for a supported route, using up to three
dirt blocks to climb when walking alone cannot reach the destination. House
construction replaces snow as it builds, so snowfall does not stall clearing.

Ask Wayfarer to maintain the shared base to create categorized storage inside
her house, label chests, harvest and replant wheat, and maintain supplies and
tools. Labels attach directly to chest sides as wall signs. She retains her
working kit and stores surplus items using bounded
transfers. Background decisions use 3.5 Lightning asynchronously and choose
from available chores, stopping gathering when the configured targets are met.
Full managed storage categories can gain another chest from shared supplies.
Expansion preserves existing contents and labels, reserves usable access and
labels the new chest; pending labels do not prevent using its free slots.
Farm enlargement surveys a bounded extension beside the existing field,
preserves irrigation, cane roots, roads and buildings, and plants using carried
seeds and a survival hoe. Interrupted construction resumes from observed blocks.
Wood trips carry replant saplings, restore felled trees and collect nearby
sapling drops. Obstructed stumps retain a debt until a safe matching replacement
is observed; missing saplings prevent further unrenewed cutting.
Tool upkeep replaces worn working tools and maintains undamaged shared spares,
preserving damaged and custom tools. Workshop upkeep maintains a modest fuel
reserve independently of torch demand. Managed buildings use an observed
baseline for small repairs; original openings, player renovations and removed
fixtures stay intact. Unexplained large losses require review.
Sorting groups items by storage category and visits nearby categories first;
authorized mixed supply chests also participate in withdrawal distance ordering.
Pending metal batches retain their allocated input, fuel and collected output.
Older stranded batches can fetch missing supplies and make plank fuel from
stored logs. Finished ingots are delivered together, with earlier storage only
when inventory space is needed or work resumes after interruption.
Background failures go to logs and status. Chat is for conversation and human
request updates, with missing supplies explained in ordinary language.
Casual conversation uses chat history without internal chore diagnostics.
Kev first distinguishes conversation, factual questions, and physical
requests; Lightning selects a supported action for actual requests. Unsupported
requests are remembered in `capability_requests` without interrupting current work
or promising an action that has no skill. Casual replies avoid repeated follow-up
questions. If a reply contains only an unwanted question, the worker requests a
statement within the existing deadline and round limit. Chat exchanges use
openai_leap's Markdown rendering and include the exact request, raw response and delivered message in
`<gameDir>/wayfolk/chat-dumps/`. Set `WAYFOLK_CHAT_DUMP_DIR` to override the path;
keep dumps out of version control.
Lightning can call focused read tools for current shared stock, crop maturity,
carried inventory, jobs and remembered locations. Reads run through the game
thread's bounded query queue while jobs continue. Missing observations are
reported as unavailable. A small sourced Minecraft 1.20.1 reference covers ore
heights, polar bears and Nether-portal construction, and explicitly reports unknown topics. Every tool round
is included in the Markdown dump; the base context does not contain chest contents.
Recipe questions use the running game's recipe manager and active datapacks,
with ingredient counts, crafting shapes and cooking times read only when requested.
Asking her to make more torches queues a remembered request, interrupts
background work at a safe checkpoint, crafts from shared ingredients (including
charcoal when needed), reports the destination, and resumes background work.
Asking her to smelt the iron queues the same kind of priority work. She processes
supplied iron in small batches, deposits ingots in Metals & Fuel storage and
reports actual deliveries. Copper and gold remain for background work. Collected
ingots retain a storage receipt if depositing is interrupted or blocked.
Asking for an iron pickaxe queues one new tool from existing shared ingots and
sticks, then deposits it in Tools storage. It preserves her working pickaxe,
reports the destination and resumes other work. It can interrupt a longer iron
order after the current furnace batch finishes; it does not require more smelting.
Asking her to craft other items, such as "a compass and a clock", queues one
request with each named output. The model returns typed item IDs and counts,
checked against the game's item registry; unknown names get a clarifying
question instead of a guess. She reads the server's recipe manager, checks
shared chests, asks the server which observed items fit each ingredient, then
crafts that exact recipe and delivers each output to its storage category
(uncategorized items go to the Drop Off chest). She reports exact missing
ingredients and does not spend anything for an output she cannot finish.
Buckets and other crafting remainders are returned. Requests can prepare planks
and sticks from shared wood, gather small amounts of exposed cobblestone while
restoring the ground, and restore a missing registered workshop crafting table.
Conversions use the live recipes and bounded plans. Smelting, stonecutting,
smithing, special recipes and other intermediate ingredients remain separate abilities.

Placing chests is separate from crafting them. Ask her to place existing plain
chests, or a double chest (two joined chests), at your captured location or near
a crafting table. She retrieves the batch from shared supplies, preserves custom
items and working tools, checks floor/lid/access clearance and verifies the joined
container before reporting completion. Placement and transfer receipts survive reload.
An unknown room needs a location; it is never replaced with a nearby building.
Requests for houses and storage buildings retain an explicit cobblestone material.
Exact "here" sites remain exact; requests without an exact site can survey nearby
safe alternatives. Protected or occupied sites remain concrete blockers, and a
building is unfinished until its furniture and connecting road are usable.
Asking to plant sugar cane queues a small patch from shared supplies beside
existing nearby water. Suitable dirt or sand stays intact, the wheat field and
roads are protected, and planted roots are checked on resumption. The remembered
patch is protected from later building and road plans. This plants supplied cane;
finding or gathering wild cane is a separate, unsupported ability.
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
Roads widen to two walking lanes, choosing supported corridors around protected
buildings and crops. Earlier access stays recorded if a farm approach needs a
new route. Owned torch posts move out of the widened surface, with their
replacement verified before the old post is recovered. The bot walks both
lanes before recording completion.
Navigation routes around fences, walls and gates instead of jumping onto them.
Storage visits use remembered doorways, including a door the bot partly occupies.
Navigation checks whether a door is open before interacting. Opening a door
also checks its current state before clicking, keeping already-open doors open.

The storage shed includes a labeled double Drop Off chest. Background upkeep
sorts recognized exploration loot from both halves into shared storage, leaves
unrecognized items in the input chest and reports full or unavailable destinations.
Supplied raw iron, copper and gold, including their ore blocks, are smelted in
batches of at most eight and stored as ingots. Input, fueling and output receipts
survive reload; other furnace jobs are preserved. Supply targets drive crafting.
Explicitly authorized mixed chests can also supply ingredients and tools.
Stock checks and withdrawals include those chests, while sorting deposits into
categorized storage and preserves the human's label.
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
`WAYFOLK_DECIDE_MODEL`, `WAYFOLK_ROAD_MODEL`, `WAYFOLK_CHAT_ROUTE_MODEL`,
`WAYFOLK_SYSTEMONE_BASE_URL`, `WAYFOLK_SYSTEMONE_API_KEY`,
`WAYFOLK_CHAT_DUMP_DIR`, `WAYFOLK_DECIDE_REASONING`, `WAYFOLK_LLM_TIMEOUT_SECONDS`,
`WAYFOLK_LLM_MAX_OUTPUT_TOKENS`
(Responses API reasoning effort, omitted by default; the complete chat exchange
shares a deadline: 120 seconds for routed models, 30 seconds for direct models).
Factual tool exchanges use the model's
default reasoning; casual chat requests reasoning `none` and disables tools unless
explicitly configured otherwise. Switchyard's route policy can override the
requested reasoning effort. Routed calls allow 32,768 generated
tokens, including reasoning; `WAYFOLK_LLM_MAX_OUTPUT_TOKENS` overrides that
allowance independently of the input context window and request deadline.
Chat classification has a separate worker from background planning. A single
available homestead chore is selected directly. Typed choice decisions request
reasoning `none` by default, including through Switchyard; override with
`WAYFOLK_DECIDE_REASONING`. `WAYFOLK_INTENT_REASONING` overrides only human
action decisions. Tool-using chat keeps provider-default reasoning.
Planning waits use the configured request deadline. Failed replies get one brief conversational
acknowledgement; technical details stay in logs and the Markdown dump.
All LLM calls use `openai_leap`. Chat, human requests and homestead planning
default to `https://switchyard.mle.monofuel.dev/v1` with model `local`, keeping
Lightning inference on Azem while retaining calls in Switchyard's dashboard.
There is no automatic escalation or localhost/high-steel fallback.
Kev 4B Q8 (`kev-4b`) remains directly on Azem at `http://10.11.2.22:1234/v1`,
through its independent System One endpoint and `createSystemOne` in
`openai_leap` 16.0.0. `WAYFOLK_DECIDE_MODEL` selects general decisions and
`WAYFOLK_ROAD_MODEL` selects road decisions. Kev uses `/v1/systemone`; Lightning
uses chat-completion structured output. Kev has not passed the current
large action menu, so Lightning remains the default for that menu.
Kev handles the smaller conversation/activity/status/task route through System One;
`WAYFOLK_CHAT_ROUTE_MODEL` selects that model.

See [Azem, MLE Switchyard and agent traces](docs/model-routing-and-traces.md)
for the default Switchyard configuration, a direct-Azem profile, dashboard
metrics, call traces and planned verified outcome feedback. Chat dumps retain
Switchyard request IDs and served-model headers when present. Session/task
headers and outcome reporting remain future work.

Waykit AutoSort can independently merge and reorder stacks inside vanilla chests.
Wayfolk continues moving supplies between labeled categories, including the
Drop Off chest, and smelting/crafting from those supplies. Transfers inspect
current contents rather than retaining chest slot positions between ticks.
AutoSort excludes simulated-player backpacks. Neither mod requires the other.

## Build

The continuing play world runs in the sibling `../wayfolk-server/` folder on
High Steel. Connect from Prism to `127.0.0.1:25565`; the client can remain closed
between visits. See that folder's README for service controls, backups and
verified crafting trials. Keep destructive testing in disposable world copies.

For live Codex development, build `nix develop -c ./gradlew devJar` and install
the `-dev.jar` with Minecraft closed. The dev artifact serves MCPort JSON HTTP
inside the JVM when explicit Wayfolk dev mode is enabled. See
[the MCP workflow](docs/dev-mcp.md) for tools, durable event polling, writer
leases, atomic Lua deployment and player pause/resume commands.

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
`AGENTS.md`). It binds explicitly to `127.0.0.1`, including when Forge prefers
IPv6; `WAYFOLK_DEV_PORT` defaults to 25595.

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
runs 132 required tests, including owned-bot cold restore, revoked busy-craft receipts, the voice bridge, native reload during house construction and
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
Read-tool regressions check fresh storage quantities, stored wheat versus mature
crops, unavailable observations, rejected actions, request/response dumps and
busy-worker reload behavior while preserving the current job. Base-status
questions require a read call; a provider that skips it gets an uncertainty reply.
`lookup_recipe` reads fixed output recipes from the running server's recipe manager
and active datapacks. Results include recipe IDs, ingredient counts and constraints,
bounded examples of accepted items, crafting shapes/table requirements and cooking
times. Tags remain tags; example items are not an exhaustive list. Lookup is read-only
and does not prove that the bot has supplies or a skill to execute the recipe.
Special/dynamic recipes and crafting remainders are outside its scope. Missing or
truncated results are explicit. A GameTest verifies real recipes, changed registry
data, unknown items and preserved inventory/work; protocol tests verify fresh results
and complete chat dumps, and the Azem tool test checks a grounded pickaxe answer.
The requested-iron GameTest smelts multiple input types across native reload,
checks exact delivered receipts and leaves supplied copper and gold untouched.
Workshop tests start both inside and outside the site, verify construction and
furnishing across native reload, conserve materials, and preserve the original
house registry. A separate site test refuses overlap and existing structures.
Stock queries inspect nearby containers without requiring a walk to them;
empty or zero-quantity withdrawals do not send the bot on an unnecessary trip.
Farm maintenance also tills and plants an empty cell beyond an immature crop.
Harvesting walks up to the selected mature crop so neighboring wheat cannot
block the ray. A dense irrigated field beside a slab path reproduces that failure
and now passes across native reload without changing the field or nearby walls.
The farm fixture starts inside enclosed storage and walks through its door to the
field. Farm approaches use the normal bounded navigation allowance so a valid
detour around a house does not trigger a premature unreachable-crop report.
`testRestartRequests` verifies unfinished iron requests start again with delivery,
carried output, remaining input and fuel receipts retained across fresh startups.
Transfer receipts also recover when the world action completed before Lua received
its answer. Headless tests stop and restart the native runtime at iron loading,
fueling, collection, storage and torch delivery, then verify exact quantities.
Native regressions cover actions that did not execute, repeated confirmation,
conflicting inventory evidence and rejected removal of a recovery handler.
Iron-pickaxe requests are tested with missing ingots and full Tools storage,
followed by cold restarts after crafting and an unconfirmed delivery. The test
conserves exactly three ingots and two sticks, delivers one new pickaxe and
retains the bot's worn working tool without consuming any raw iron.
A compass-and-clock request blocks on missing iron and gold without spending
anything, crafts both once supplies arrive, survives cold restarts with full
Tools storage and during delivery, spends exactly four iron, four gold and two
redstone, keeps the bot's own named compass and leaves raw gold and torches
untouched. A cake request returns all three buckets. Exact-recipe crafting
refuses a full inventory or an exceeded ingredient allowance without consuming
items or dropping anything.
Sugar-cane planting uses a mixed shared chest and survives reload after its first
stalk. It replaces thin snow, clears stacked snow only at the planting cell,
preserves existing water, wheat, soil and a reserved road, conserves supplied cane,
and keeps the empty bucket, spare sand and human chest name intact.
Charcoal production also resumes across cold transfer interruptions before a
torch request finishes. Fuel checks use current furnace heat and cooking progress,
including partial fuel supplies, and preserve working sticks. An iron request
finishes an owned charcoal batch before using that furnace. The background planner
can finish the batch even when shared torch stocks already meet their target.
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
Chest labeling verifies attachment to side faces and migration of matching
standing labels. A mixed shared chest supplies requested materials, retains
other items and keeps its player-written sign.
Navigation also covers leaving chest tops without weakening the cliff guard.
Door checks open a closed door, leave an open door untouched on every tick,
repeat an opening interaction safely, and walk through both doorways.
`check` includes `native/tests/test_systemone.nim`, which verifies typed decision
requests, model routing, queued work during quiescence, malformed answer
containment and timeouts. `test_decide.nim` checks human intents through Lightning
and both road surfaces through Kev against Azem.
`test_model_reload.nim` uses a local fake HTTP server for stalled requests,
queued work, errors and timeouts. `test_lua_reload.nim` runs 1,000 multi-bot
reload/checkpoint cycles. Both lifecycle tests can be run with
`--passC:-fsanitize=address --passL:-fsanitize=address` for allocation checks.

## Source delivery

See [development workflow](docs/development-workflow.md) for the canonical master/Gitea workflow and the historical source consolidation.

## License

Wayfolk is licensed under the [MIT License](LICENSE).
