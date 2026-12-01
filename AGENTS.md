# wayfolk

Minecraft mod that spawns AI-controlled fake players into the world.

## Scope

- The AI controls fake players only. It never controls the human player's
  character.
- Standalone: no dependencies on other mods. Only the mod loader.
- Do not use Mineflayer or any external protocol-level bot client.
- First target is Minecraft 1.20.1 on Forge. Fabric and newer versions come
  after it works there.
- Test in a dedicated modpack on a peaceful world, not in other modpacks.
- Scope: a harness for LLMs to drive player bots in Minecraft. No model
  training, fine-tuning or weight changes; improvement comes from the
  harness (skills, memory, tests, prompts).

## Build

- Use the Nix dev shell (JDK 17): `nix develop -c ./gradlew build`.
- Verify mod loading headlessly with `nix develop -c ./gradlew runGameTestServer`.
  Do not launch the game client.
- `nix develop -c ./gradlew check` includes 1,000 JNI lifecycle cycles,
  isolated JVM Lua safety tests and native transaction failures. The GameTest
  server runs 133 required tests, including automatic authenticated-player
  onboarding, owned-bot cold restore, revoked busy-craft
  receipts, the voice bridge (pairing commands,
  per-turn authority checks and private browser replies), reload during house/tree/farm and
  charcoal work, categorized storage/signs, farm maintenance and request
  preemption, tool replacement, protected building sites and workshop
  construction/furnishing across reload from inside and outside the site.
  Full-storage tests conserve contents/NBT, label overflow chests, preserve
  access and recover placement receipts across cold restarts. Farm expansion
  preserves irrigation, crops, cane and roads across reload and priority work.
  Forestry requires replant supplies and verifies sapling pickup, blocked-stump
  recovery and one delivered wood batch. Tool upkeep verifies durability,
  fresh shared spares and custom-tool preservation. Building tests retain
  original openings and human edits, including while despawned/reloading;
  small repairs and independent charcoal reserves conserve their materials.
  Stock inspection is tested with a chest sealed behind walls.
  Chest labeling also starts at the precise stopping boundary outside a house.
  Road tests conserve materials across reload, reuse earlier road tiles, preserve
  mature wheat, verify walking and keep bordering roads compatible with building
  resumption. A mixed dirt-path/legacy-boardwalk route survives reload, clears
  target snow, preserves natural stone and is walked to completion.
  House observation retains the bot's original plan.
  Food transfers from a raised road enter through the doorway and preserve walls.
  Surface stone gathering on stacked snow preserves protected sites, restores
  floors and conserves stone/filler through reload. Missing filler prevents mining.
  Workshop construction without dirt uses owned plank scaffolds, recovers them
  through reload and conserves permanent building materials.
  Road renovation verifies bottom-half slabs replacing ground and removing
  raised boards. Torch-post tests keep routes clear and conserve materials
  through reload. Double-chest checks verify joining, labeling, sorting both
  halves and preserving unknown loot. Supplied raw metals smelt in the furnace
  and are stored as ingots across reload.
  Navigation checks cover stacked snow and higher bottom slabs. Torch posts
  are treated as tall obstacles; native regressions reject fence, wall and gate
  support, and a GameTest walks around a fence torch post without jumping.
  Storage visits align with remembered entrances and can open a door partly
  occupied by the bot. Door inspection exposes its open state; navigation leaves
  open doors alone. The `openDoor` world interaction checks the current state
  before a survival click, so an intervening player opening cannot close it.
  Two-lane widening reroutes a pinched farm approach while
  preserving crops and earlier access, and moves owned posts across native reload
  with material conservation. Both lanes are walked before completion.
  Torch posts
  replace ferns and clear tall vegetation only at the placement cell. Smelting
  reuses fuel already loaded in the furnace without spending spare wood.
  `check` also verifies pending chat replay
  and request snapshots.
  Cold request dispatch retains in-flight metal and delivery receipts across
  three fresh native startups. Farm upkeep approaches the selected mature crop
  before aiming, so neighboring tall wheat does not block the ray. Its GameTest
  preserves external irrigation, an interior torch, walls and bottom slabs across
  reload, with harvested wheat conserved in storage.
  It starts inside enclosed storage and exits through its door. Farm approaches
  use the normal bounded navigation allowance; the shorter 300-tick limit
  expired during a valid 23-step detour from the house in the saved base.
  Run the Nim regressions with
  `nix develop -c nim r native/tests/test_lifecycle.nim` and
  `nix develop -c nim r native/tests/test_navigation.nim`.
- Normal come/follow/upkeep travel requests Minecraft's `PathFinder` with its
  `WalkNodeEvaluator` through the bounded server-thread `path` query. An unspawned
  player-sized context supplies navigation geometry; the existing fake player
  walks the returned nodes, opens wooden doors and jumps through normal inputs.
  Never teleport, change movement attributes, or claim arrival on another floor.
  Search is bounded to 48 horizontal blocks/4096 visited nodes; unsupported or
  unreachable routes remain explicit. Come gives up after three blocked attempts.
  Compatible native/Lua reloads preserve approach jobs; the Java query needs a
  cold jar installation. GameTests cover normal come across a wall, closed door,
  elevation and reload, plus a sealed target that stops retrying truthfully.
- `native/tests/test_routes.nim` checks the retained surveyed planner around walls and short
  pillars for escaping cliffs. Surveyed navigation stays within a 32x16x32 box;
  it never assumes unknown terrain is walkable or jumps at an unclimbable wall.
- Most mod logic belongs in Nim under `native/`; Java stays a thin shim.
- Use `openai_leap` for all LLM calls. Chat, human-request selection and homestead
  planning default to `https://switchyard.mle.monofuel.dev/v1`, model `local`:
  Azem's Nemotron 3.5 Lightning, with no cloud fallback. Do not enable automatic
  escalation or localhost/high-steel inference without a user request.
  Kev's independent endpoint defaults to `http://10.11.2.22:1234/v1`;
  `WAYFOLK_SYSTEMONE_BASE_URL` and `WAYFOLK_SYSTEMONE_API_KEY` override it.
  Never send Kev's System One requests to Switchyard's chat endpoint.
  Kev 4B Q8 (`kev-4b`) handles road-surface
  choices through `openai_leap.createSystemOne` and `/v1/systemone`.
  `docs/model-routing-and-traces.md` documents direct Azem, the optional MLE
  Switchyard service and trace collection. Chat dumps include per-round
  Switchyard request IDs and served-model headers when present. Session/task
  headers and outcome-feedback delivery remain future integration work.
  `WAYFOLK_DECIDE_MODEL` selects the general decision model;
  `WAYFOLK_ROAD_MODEL` selects the road model. Kev is routed to System One;
  Lightning uses chat-completion structured output. Kev has not passed the
  large action menu, so keep Lightning on physical request selection. Kev routes
  chat through a separate conversation/activity/status/task decision;
  `WAYFOLK_CHAT_ROUTE_MODEL` selects its model.
  Isolated fake HTTP
  servers for lifecycle tests are not inference providers.
- The Nim library must be built with `-d:noSignalHandler`. Library build
  flags live in `native/wayfolk.nims` (not `config.nims`, which would leak
  `--app:lib` into `native/tests/`).
- The Java/Nim buffer layout is defined only in `native/bridge.nim` and
  exported as constants; Java (`Bridge.java`) must read offsets from the
  generated `Wayfolk` class, never hard-code them.
- Default Lua lives in `native/lua/`. The copies in `<gameDir>/wayfolk/lua/`
  are user-editable and never overwritten by the mod.
- Lua C code runs inside the JVM. Use the protected adapter in `lua_adapter.c`
  for every allocating or metamethod-invoking API operation. Nim callbacks
  return through the guarded dispatcher before C raises a Lua error; never
  call `lua_error` directly from a Nim frame. The budget hook lives in C.
- Lua bootstrap is read-only. Reload all four files atomically, stage every
  folk against cloned memory, and activate only after every validation passes.
  Lua finalizers are disabled; do not re-enable them without a bounded C path.
- After cloning: `git submodule update --init` (Lua sources).
- Nim deps come from `nimby.lock` (global storage, workspace `nim.cfg` in the
  parent dir). genny is the sibling `../genny` checkout, not in the lock.
- libcurl is linked with an rpath from the Nix shell (`WAYFOLK_CURL_LIB`);
  a bare `dlopen` of libcurl fails inside the JVM on NixOS.
- The game must run on a JVM from the same nixpkgs pin as this flake, or the
  `.so` fails with a `GLIBC_x.yy not found` error. Launch Prism with
  `nix run ../2026-modding` and keep both `flake.lock` files on the same
  nixpkgs rev.

## Dev mode

Enabled only by env vars on the game process; normal play is unaffected.

- `WAYFOLK_DEV_NATIVE=<path to build/reload-v1/current.json>` turns on native
  hot reload and the dev API. Launch Prism with
  `WAYFOLK_DEV=1 nix run ../2026-modding` to set it. After
  `nix develop -c ./gradlew buildNative`, the running game swaps in the new
  library through the reload coordinator (or `/wayfolk reload-native`). The
  legacy `build/native/libwayfolk.so` setting maps to the new manifest after
  installing the updated Java/JNI jar. Never publish to the old watcher path.
- `WAYFOLK_DEV_API=1` turns on only the dev API.
- Never replace or overwrite the installed mod jar while Minecraft is
  running. Forge loads classes lazily from the open archive; changing it can
  crash the server with missing-class errors. Use native/Lua hot reload while
  the game runs and install Java or JNI changes only after it stops.
- Reload rules: pause dispatch, request quiescence, poll stopped workers, then
  dispose them. Never join network work or unload active native code on a
  server tick. HTTP defaults to 30 seconds; reload quiescence has a five-second
  deadline. A busy worker rejects reload and resumes the current generation.
- Generated genny bindings own prepare/activate/rollback/commit and ABI
  checks. Modify the generator in `../genny/src`, never generated JNI files.
  Preflight must use extracted class resources; Forge's virtual code-source
  paths are not usable as a child JVM classpath.
  Every activation and rollback permanently invalidates previous Java handles.
  String-returning JNI exports must retain Nim storage until Java copies it,
  then release it; do not return a temporary string's `.cstring`.
- Preserve active jobs with registered resumers and verified checkpoints.
  Record explicit block ownership before permitting a reload checkpoint.
  Legacy tasks without a resumer must finish naturally or reject reload.
  Snapshots must persist successfully before retiring the old generation.
- Drain worker result channels after joining, close them, and reset their
  storage before reuse. Nim 2.2.4's channel `close()` leaves a freed queue
  pointer behind; reopening the same storage without resetting it corrupts
  memory.
- Keep yielding Lua tasks within the per-tick instruction budget. Spread
  building-site scoring over ticks instead of raising the budget.
- Bootstrap compiles the four bounded Lua chunks before starting the unchanged
  200k-instruction/50ms execution allowance. Execute them in original dependency
  order; compilation never authorizes unbudgeted Lua execution or world writes.
- Requested chest placement uses existing plain chest stacks and exact transfer/
  placement receipts. Verify 27/54-slot containers, joining, lid clearance and
  usable access; do not recraft an earlier delivered order or spend custom items.
  Preserve requested building material independently of wood used for furniture.
  Building furnishing withdraws stored plain chests by exact slot from Stone &
  Building before computing plank demand, and crafts only the deficit. Request
  reservations stay in storage first. Each active receipt keeps its absolute
  carried target (baseline plus output made so far, even before any output) and
  a placement order its plain baseline; custom chests are never used. The
  carried counts behind those floors persist in `furnish_stock` so a reload
  mid-batch does not credit withdrawn chests to a request. An unreadable or
  unreachable storage source only drops its stock; missing metadata and transfer
  failures still stop. Furniture repair uses the same preparation. Furniture
  chests are placed from an exact plain carried stack, never a named or custom one.
- Nonexact building sites use observed terrain windows and real Minecraft paths.
  Yield between protection checks/reservations; repeated protected sites must not
  exhaust one tick and restart the same survey. Exact HERE sites stay captured.
  `build.lua` is close to its 256 KiB cap: move helpers into the other
  existing Lua sources instead of increasing that limit.
- Thin snow is replaced during placement; stacked layers need targeted removal
  at the placement cell. Skip general snow clearing during snowfall, and confirm
  placed blocks from the world rather than visibility.
- Local cobblestone gathering is capped at eight per trip and requires a
  pickaxe, reserved dirt filler and dry supported ground. Preserve building,
  road and farm buffers; record owned excavation before restoration and finish
  the mining receipt before permitting a placement checkpoint. Restore each
  floor tile before collecting drops or moving on. Use the workshop's planned
  furnace site for requests once its shell exists.
- Building placement crouches before aiming and waits for the actual ray hit;
  the crouched eye height is 1.27 for this Minecraft version. `lookAt` accepts
  an optional eye height without changing the Java/JNI buffer layout.
- Building scaffolds use dirt or spare planks, with explicit per-block ownership
  and actual material tags. Reserve three spare planks when dirt is unavailable;
  score only heights supported by available or recoverable scaffold blocks.
- Settlement roads use bounded terrain surveys and compact resumable plans.
  Asynchronous `decide` requests choose between recessed wooden slab and dirt
  path construction using terrain, snow and supplies. Store each tile's expected
  surface; legacy three-coordinate plank plans remain valid. Dirt paths use
  survival shovel interactions and retain confirmed boards and natural stone.
  Keep building footprints and farmland blocked during planning, account for
  the finished walking surface, and verify traversal before marking completion.
  New building sites preserve roads; existing buildings accept confirmed road
  tiles outside their footprints. Never remove permanent road tiles as temporary
  job cleanup.
  The `boardwalk` decision key now means bottom-half wood slabs replacing the
  ground, never raised planks. Renovate legacy raised routes from their recorded
  tiles, retaining explicit excavation replacement materials during recovery.
  Require dry support and reject adjacent fluid before opening the floor.
  Verify walking at slab height and keep torch posts beside the walking surface.
  New distant connectors may branch from observed, reachable tiles of a completed
  home-connected road. Preserve their recorded source across reload/repair and
  reject grading that would replace another road's surface before any excavation.
  Reuse an observed, recorded dry double-slab step at its unchanged height when
  the resulting half-step profile is usable; never raise its recorded position.
  Two-wide plans retain a shoulder, corridor offset and earlier access when
  rerouted. Protect all recorded surfaces and mark width two only after both
  lanes are built and walked. Persist an owned post's replacement site, verify
  its new fence and torch, then recover the old post. Retain the relocation
  receipt across reload.
  Before incorporating extra matching slabs, inspect their type and waterlogging.
  Reuse dry bottom slabs; do not assume an unrecorded slab has the correct shape.
  Wall torches above the walking surface are passable and must be preserved.
- The storage shed's labeled double Drop Off chest uses one combined-container
  anchor in the `inbox` category. Sort recognized items in bounded trips;
  leave unknown loot there and preserve item data through inventory transfers.
  Supplied iron, copper and gold inputs smelt in batches of at most eight.
  Persist input, outstanding fuel and output receipts before reload checkpoints;
  keep another furnace job's materials intact and store the finished ingots.
  General sorting must reserve pending metal input/fuel debt and collected
  output. Resume older batches by fetching missing input and preparing plank
  fuel from stored logs. Accumulate bounded output for one storage delivery;
  preserve receipts when inventory pressure or an interruption requires an
  earlier deposit. Group inventory sorting by nearby category, and include
  authorized mixed sources in withdrawal distance ordering.
  Explicit iron-smelting requests use the priority request queue and process only
  supplied iron. Collected output retains a storage receipt until deposited;
  request delivery counts update with verified transfers, including across reload.
  Iron loading, fueling, collection and storage, plus torch deliveries, use
  `jobs.transfer` with a persistent `__transfer` receipt. Keep the inventory
  baseline, operation payload and confirmed quantity until its handler commits
  the counters. Handlers must be idempotent against their saved baseline.
  Iron-pickaxe requests craft one new tool from three existing shared ingots and
  two sticks, retain the bot's working tool and deposit into Tools storage through
  the same delivery receipts. Persist the absolute carried crafting target before
  crafting, so retries and cold recovery do not make an extra tool. Keep missing
  supplies or blocked storage explicit. Pickaxe requests take priority over a long
  iron order after its current owned furnace batch is safely finished.
  General crafting requests use one `craft_items` action whose structured
  decision also returns up to four typed item IDs and counts. Do not add a
  per-item action or hand-authored recipe. Validate names against the live item
  registry and refuse unknown names or merged counts above 64 instead of
  guessing. Queued requests keep the original message and per-output receipts.
  Plans use the live recipe manager with the server confirming which observed
  candidates each ingredient accepts and what remainders crafting leaves.
  Execution uses `query.craft` for the chosen recipe with a per-item allowance;
  it never consumes reserved, damaged or custom-tagged stacks and refuses
  before consuming anything if the outputs and remainders do not fit. Missing
  metadata or unreadable chests are incomplete observations, not missing
  ingredients. Non-crafting recipes (smelting, stonecutting, smithing),
  special recipes remain explicit limits. Fixed crafting intermediates use the
  same bounded live-recipe planner, including paper/books for bookshelves; recipe
  probes never imply supplies are owned. Missing tag membership or metadata stays
  incomplete rather than becoming a fabricated ingredient or zero stock.
  Bound prerequisite plans, confirm conversions against live recipes and reserve
  enough supplies for both a missing workshop table and the requested output.
  Gather missing cobblestone only through the existing bounded, restorable quarry
  skill. Restore a table only at its registered workshop furniture cell; preserve
  unknown and occupied cells. Bridges
  without candidate/remainder metadata block execution until the updated jar
  is installed.
  Orders larger than one inventory load craft and deliver in bounded rounds
  sized by free slots and the server's space refusal. Before crafting, the
  bot's own copies of the output move to the highest slots, so deposits (lowest
  matching slot first) take only newly crafted items, capped at carried minus
  its own count.
  Typed items override a mismatched torch or pickaxe action. Unknown request
  kinds are refused; they never fall back to torches.
  Sugar-cane requests plant a small patch from shared supplies beside existing
  nearby water. Choose suitable natural dirt or sand, protect buildings, wheat
  and every recorded road cell, and verify the actual planted roots across reload.
  Retain the patch's positions in memory so later building and road plans avoid
  them. Snow handling stays limited to the placement cell. Reuse existing water
  and soil instead of spending an unnecessary bucket or sand. This skill plants
  supplied cane; it does not find or gather wild cane. Action decisions must match
  the requested verb rather than substituting another action on the same item.
  Cold startup resolves supported unconfirmed transfers from carried quantities;
  conflicting evidence retains the receipt and waits before retrying. Staged
  Lua bundles must keep a compatible handler for every pending transfer.
  Charcoal batches use the same receipts for logs, fuel and output, with persistent
  input and fuel debt. Use observed furnace burn time, cooking progress and Forge
  fuel durations when deciding how many sticks are still needed. Finish owned
  charcoal before an iron request takes the furnace. Offer completion to the
  planner even when torch stock targets are already met.
- Chest labels are wall signs attached directly to chest sides by crouching.
  Remember the chosen side across reload and remove old standing labels only
  when their text matches the managed category. Preserve player-written labels.
  Explicitly authorized mixed chests are shared supply sources for stock checks
  and withdrawals; sorting still deposits into categorized storage. The human
  authorized the double chest labeled "monofuel's stuff" in their house.
- Chat is conversation with monofuel, not error logging. Background failures and
  routine chore, road and building progress belong in logs and status.
  Human-request updates can explain
  missing supplies in ordinary language; do not broadcast raw internal errors.
  Private `/tell` inputs are targeted events with the sender UUID as recipient.
  Keep that route on queued requests, worker replies and reload snapshots.
  Separate private histories and filter private requests from unrelated chat
  observations. Never fall back to public chat for an offline recipient.
  Use decorated system messages for bot speech; fake players cannot sign chat.
  Player-taught facts live separately from gameplay checkpoints. Keep their
  authoritative sender UUID and private/public scope through classification,
  queued replies and native restore. Disk writes belong on the chat worker;
  acknowledge memory changes only after the durable tool result. Preserve the
  facts directory on reload and in complete server backups. Speaker locations
  come from the message's player snapshot, never the bot's own position.
  Named-place lookups on the game thread read only a fact cache the chat
  worker fills at startup and after each durable write; a cold store reports
  pending rather than reading files on a tick. Out-of-band file edits appear
  after a memory tool call or restart. Clarification questions expire by
  persisted wall-clock age, since uptime ticks restart with the server.
  Named crafting routines are bounded data in gameplay memory. Learn only after
  every requested output is delivered; each repeat needs fresh receipts and live
  recipe/material/station/storage checks. Preserve scope, owner and revisions,
  and never execute learned text as Lua. Recipe probes may include gatherable
  cobblestone without assuming it is owned. Explore alternate prerequisite
  recipes within the search budget. Park working output tools after gathering,
  immediately before crafting, because gathering can equip them again.
  Names change only on an explicit human request. The original fake-player UUID
  and `identityName()` remain stable; use that key for native state and saves.
  The current profile/display name can differ and vanilla player lookup uses it.
  Preserve profile properties, refresh client pairing/profile views, and load
  the chosen player-NBT name before handing its authoritative value to native
  state. Refuse collisions, including offline whitelisted humans. Preserve
  private routing through aliases and never derive a new UUID from a chosen name.
  Administrative respawn by a chosen name must resolve its original identity.
  Keep the latest despawned gameplay state available while asynchronous writes
  are in flight, including in native snapshots; reloading an older file must
  not discard recent requests or memories. Reset this transient state per world.
  Chat Markdown dumps use openai_leap and include exact context, raw replies and
  delivered text in `<gameDir>/wayfolk/chat-dumps/`, including after native reload.
  `WAYFOLK_CHAT_DUMP_DIR` overrides the directory. Keep dumps gitignored.
  Real unsupported requests are remembered in `capability_requests`; reports
  of the human's own activity must not create jobs or capability gaps.
  Waykit AutoSort may reorder stacks within shared chests. Keep transfers based
  on current contents; Wayfolk remains responsible for moving resources between
  categorized chests and processing them. Do not add a dependency on Waykit.
  The next conversation goal is focused Lightning tool calls for world facts
  and Minecraft lookup, rather than a larger default context. Keep calls
  asynchronous, preserve ongoing jobs and include tool rounds in the dumps.
  Read tools inspect remembered shared containers, crops, carried inventory,
  current work and base locations. Unavailable containers produce incomplete
  quantities, never assumed zeros. Failed world reads stay unknown. A definitive
  invalid-item response may list separately counted observed matching IDs;
  a plural group is not silently narrowed to one item or treated as zero.
  Storage roles, observed block types and actual reachability are separate facts.
  The settlement read includes
  built shell materials and channel-scoped request receipts: requested buildings
  keep their requested material and status apart from built ones, and chest
  placements report only cells their receipts confirm. The action stage offers
  `status` so a misrouted question is answered by reading, without a job or
  capability gap. Casual replies are told the message started no work. Exchanges allow at most four model rounds and
  eight tool calls, with ten-second world-read deadlines. The local sourced
  Minecraft reference covers ore heights, polar bears and Nether-portal
  construction (a world structure, not an inventory recipe). When that reference
  has no note, ordinary noncritical Minecraft questions may use model knowledge,
  with brief uncertainty only for a requested detail that is actually uncertain.
  This never substitutes for world, recipe, inventory, location or job reads.
  Tools cannot mutate the world or load chunks. Pending interpretation chatter
  about unstarted physical work belongs only to routed tasks, never factual Q&A.
  `lookup_recipe` reads the running server's RecipeManager and active datapacks.
  Keep ingredient constraints/tags intact and label accepted item samples as examples.
  Include output quantities, shapes, table requirements and cooking times when
  exposed. Bound scans, recipes and response size; report truncation and incomplete
  ingredient data. It covers fixed outputs, not special/dynamic recipes or crafting
  remainders. A recipe result does not establish supplies or grant a physical skill.
  The whole exchange shares the configured HTTP timeout, including world reads;
  each round receives only the remaining budget. Routed exchanges default to
  120 seconds, direct exchanges to 30; `WAYFOLK_LLM_TIMEOUT_SECONDS` overrides
  either. Leave Responses reasoning effort
  unspecified for factual tool exchanges: forcing `none` caused skipped tool calls and repetitive
  fabricated farm answers on the current Azem model. Base-status questions require
  a tool call, with an uncertainty reply if the provider ignores that requirement.
  Casual chat disables tools and requests `none` reasoning by default, including
  routed requests. Tool exchanges leave effort unspecified. Switchyard's route
  policy can override the requested effort.
  Typed choice decisions request reasoning `none` by default on every route;
  `WAYFOLK_DECIDE_REASONING` overrides it. Human action decisions use
  `WAYFOLK_INTENT_REASONING`, falling back to `WAYFOLK_DECIDE_REASONING`, then
  `none`; `low` took about a minute per request through Switchyard. Long background reasoning can occupy
  Azem and delay foreground replies despite independent client workers.
  Routed chat and planning default to 32,768 generated tokens, including
  reasoning. `WAYFOLK_LLM_MAX_OUTPUT_TOKENS` overrides the generation allowance;
  it does not limit input context. Keep chat classification on its independent
  worker so background planning cannot block it. Both workers participate in
  quiescence, snapshots, generation checks and shutdown. Select a sole available
  homestead chore directly; derive planning waits from the configured deadline.
  A failed human chat exchange gets one brief acknowledgement, with raw errors
  confined to logs/dumps. Kev routes
  factual Minecraft questions as well as base questions to the read-tool path.

- Bot ownership and browser voice are described in `docs/voice.md`. Authority
  comes only from server-authenticated UUIDs: the chat event's actor, the
  `/wayfolk pair` sender and the `/wayfolk owner` target. Never from names in
  text, recalled memory or recognized speech. Voice turns enter the existing
  private chat path; `libwayfolk_voice` stays loaded across native reloads and
  never makes network calls on the server tick. Ownership and voice-session
  changes never write files on the tick: ownership writes go through the
  existing IO thread with an ack, voice sessions through the voice writer.
  Report grants and pairings only after the confirmed write; revocations apply
  immediately. State-changing voice HTTP/WS requires an exact allowed Origin.

### Dev API (for agents)

JSON over HTTP on `127.0.0.1:${WAYFOLK_DEV_PORT:-25595}`, dev mode only.
Bind explicitly to IPv4 loopback; Forge can prefer IPv6, which otherwise
causes `wf` to fail against the documented address.
Use `scripts/wf`:

- `wf status`: tick, folks and players with positions, bridge timing,
  native generation and reload phase/request/build IDs/rejection reason.
- `wf logs [since]`: wayfolk log lines (chat, Lua logs, LLM errors,
  reloads) with sequence numbers; pass the last `next` to tail.
- `wf cmd "time set day"`: run a server command as op, returns its output.
- `wf chat <player> "follow me"`: inject chat as an online player (folks
  hear it and reply), for testing behavior without a human typing.
- `wf lua <folk> "return me.x"`: evaluate Lua in a folk's sandbox against
  the latest snapshot.
- `wf reload native|lua`: request a reload and return its ID promptly;
  `/reload/status` reports progress even when the world is paused.

## Working rules

- The continuing world is the private dedicated server in `../wayfolk-server/`.
  Its user service is `wayfolk-server`; Monofuel connects at `127.0.0.1:25565`.
  Read its README before server operations. Preserve the original Prism backup,
  check for connected humans before restarts and use disposable copies for
  destructive tests. The loopback dev chat API accepts the whitelisted owner
  while offline. GameTests run separately in `build/gametest-run/` and seed the
  current four-file policy bundle before launch.

- Dev builds embed a stable MCPort server at
  `http://127.0.0.1:${WAYFOLK_DEV_MCP_PORT:-25596}/mcp`. Read
  `docs/dev-mcp.md` before using its development tools. The production jar has
  no MCP library. No companion process or SSE transport is used.
  Build the MCP library and its standalone tests with `useMalloc`; retained
  journal buffers can outlive their allocating thread. Project Nim configs
  supply the flag and the service rejects unsafe builds.
- `.codex/config.toml` configures future project sessions. An existing active
  session can use `scripts/wf mcp <tool> '<JSON arguments>'` without a new
  worker. Keep event waits below 45 seconds, preserve the durable cursor and
  respect player development pause. Never resume paused goal work implicitly.
- Player corrections, actual capability gaps and significant failures are
  evidence for scoped authorized development under `goal.md`. Coalesce repeated
  reports, inspect exact chat traces, claim/renew the single writer lease,
  verify the original requested result and persist completion evidence.
- Deploy Lua as a complete four-file bundle through the reload coordinator.
  The usual `wayfolk/lua` path becomes a directory link; publication switches
  it atomically after validation. Keep its sibling source generations for
  rollback. Never copy individual deployment files into an active bundle.

- Read `goal.md` for the current bot objective, priorities and progress. When
  the user asks to work on that goal, implement the next useful increment and
  update the file with verified progress and the next milestone.
- Avoid making changes without being directed by the user.
- Do not assume design decisions. If something is not written here or in
  `README.md`, ask.
- Keep this file and `README.md` current as decisions are made.

## Git delivery

- `wayfolk/` on `master` is the authoritative source checkout. Completed work
  must be committed, integrated into master and pushed to the configured Gitea
  remote as part of delivery. A server deployment does not replace Git delivery.
- Preserve existing edits with a coherent checkpoint before integration; do not
  leave completed development indefinitely in isolated snapshot repositories.
  Keep unfinished candidates separate and label their actual qualification state.
- Source integration and publication do not authorize changing the live server,
  replaying world orders or resuming a human-paused development campaign.
