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
  server runs 50 required tests, including reload during house/tree/farm and
  charcoal work, categorized storage/signs, farm maintenance and request
  preemption, tool replacement, protected building sites and workshop
  construction/furnishing across reload from inside and outside the site.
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
  replace ferns and clear tall vegetation only at the placement cell. Smelting
  reuses fuel already loaded in the furnace without spending spare wood.
  `check` also verifies pending chat replay
  and request snapshots.
  Run the Nim regressions with
  `nix develop -c nim r native/tests/test_lifecycle.nim` and
  `nix develop -c nim r native/tests/test_navigation.nim`.
- `native/tests/test_routes.nim` checks surveyed routes around walls and short
  pillars for escaping cliffs. Surveyed navigation stays within a 32x16x32 box;
  it never assumes unknown terrain is walkable or jumps at an unclimbable wall.
- Most mod logic belongs in Nim under `native/`; Java stays a thin shim.
- Use `openai_leap` for all LLM calls. Bot inference uses Azem at
  `http://10.11.2.22:1234/v1`; do not use localhost/high-steel LM Studio or
  another provider as a fallback. Nemotron 3.5 Lightning handles chat, human
  requests and homestead planning. Kev 4B Q8 (`kev-4b`) handles road-surface
  choices through `openai_leap.createSystemOne` and `/v1/systemone`.
  `WAYFOLK_DECIDE_MODEL` selects the general decision model;
  `WAYFOLK_ROAD_MODEL` selects the road model. Kev is routed to System One;
  Lightning uses chat-completion structured output. Kev has not passed the
  current intent regression, so keep Lightning on human requests.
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
- The storage shed's labeled double Drop Off chest uses one combined-container
  anchor in the `inbox` category. Sort recognized items in bounded trips;
  leave unknown loot there and preserve item data through inventory transfers.
  Supplied iron, copper and gold inputs smelt in batches of at most eight.
  Persist input, outstanding fuel and output receipts before reload checkpoints;
  keep another furnace job's materials intact and store the finished ingots.

### Dev API (for agents)

JSON over HTTP on `127.0.0.1:${WAYFOLK_DEV_PORT:-25595}`, dev mode only.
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

- Read `goal.md` for the current bot objective, priorities and progress. When
  the user asks to work on that goal, implement the next useful increment and
  update the file with verified progress and the next milestone.
- Avoid making changes without being directed by the user.
- Do not assume design decisions. If something is not written here or in
  `README.md`, ask.
- Keep this file and `README.md` current as decisions are made.
