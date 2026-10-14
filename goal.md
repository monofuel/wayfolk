# Wayfarer's shared homestead

## Current goal

Make Wayfarer useful around the shared base: maintain the farm, organize and
replenish supplies, replace tools, build a communal workshop, and connect the
buildings with usable paths. She should make steady progress in the background
without needing constant instructions or client restarts. Aim for autonomous
solo play around the base: she notices useful work and chooses what to do next
even when the human has given no orders.
Support multiple buildings and roads as the settlement grows, rather than
assuming there can only be one remembered house or construction project.

The human handles exploration, gathering iron, and bringing back other resources
that are beyond her current abilities. Treat resources as communal for now.
The human has a separate house; Wayfarer has already built hers around the wood
storage chest and crafting bench. Preserve both houses and the existing farm.

## Planning and human requests

Use Nemotron 3.5 Lightning more actively for asynchronous planning and decisions.
Use `openai_leap` for every LLM call and only Azem for bot inference. Keep
Lightning on chat, human requests and homestead planning. Kev 4B Q8 (`kev-4b`)
handles road-surface choices through `createSystemOne` in `openai_leap` 16.0.0.
Do not use localhost/high-steel LM Studio or another provider as a fallback.
Kev uses `/v1/systemone`, not chat completions. `WAYFOLK_ROAD_MODEL` selects
its model; `WAYFOLK_DECIDE_MODEL` selects general decisions. Kev passed both
surface choices against Azem but has not passed the current intent
menu, so keep Lightning handling that menu. Do not change the library here.
Give it a compact account of the actual world, shared stocks, available skills,
current job, unfinished plans and recent failures. Let it choose useful next
steps and revise plans when conditions change. Model calls must stay off the
game tick; Wayfarer can continue safe work or wait while a decision is pending.
Avoid asking the model on every tick or repeating unchanged blocked plans.

Execute plans through verified survival skills and resumable jobs. Check the
world and inventory after actions instead of treating model output as proof of
success. Expand available skills as the goal progresses so independent play is
not limited to repeating a few chores forever.

Natural-language requests should result in work, not only a chat reply. For
example, "hey, can you please make more torches, I ran out" should create a
remembered task: check shared stock, fetch or produce the needed ingredients,
craft torches, and put them where the human can collect them. Clearly report
where the result is, or explain a specific blocker if she cannot finish.

Explicit requests take priority over autonomous chores. Pause background work
at a safe checkpoint, retain its progress, carry out the request, and return to
autonomous play afterward. Follow, stay and stop instructions still take
precedence. Pending requests and plans should survive supported reloads and
restarts without duplicating completed actions.

## Current progress

- [x] Build Wayfarer's house around the wood chest and crafting bench.
- [x] Start a small, lit wheat farm beside the house.
- [x] Gather wood, deposit it in a remembered chest, and obtain or craft an axe.
- [x] Make native and Lua reloads recoverable, with job checkpoints and bounded
  Lua execution. Both reload types have succeeded in the running client.
- [x] Remember categorized shared chests, craft and place additional storage,
  and sort carried supplies while retaining the working kit. Verified in two
  GameTests and the live base.
- [x] Implement sign crafting/text, mature wheat harvesting/replanting,
  bounded surplus transfers, tool replacement and charcoal-based torch
  production. Verified headlessly. All five storage signs are also confirmed
  in the saved play world. Live maintenance has harvested repeatedly, the food
  chest contains eight wheat and surplus seeds, and all eight crop cells are
  planted. Live torch delivery is also verified.
- [x] Implement remembered torch requests that interrupt background work at
  checkpoints and resume it afterward. Verify queued deliveries and smelting
  across native reload in GameTests, plus chat replay and request snapshots in
  a Nim regression. Live chat now acknowledges a torch request, interrupts
  homestead work and resumes it afterward. The remembered eight-torch request
  is complete in the live world, with eight torches confirmed in the workshop's
  Stone & Building chest at (19, 71, -11).
- [x] Connect available background chores to asynchronous 3.5 Lightning
  decisions. In the live world she replenished planks and labeled all five
  chests. Waiting is available only after useful chores are exhausted or
  cooling down; unchanged waiting states reuse the plan. Failed chores retain
  independent cooldowns so different missing supplies do not reset each other.
- [x] Add a bounded settlement registry and small workshop/storage-shed
  blueprints. Save purpose, plan, footprint, entrance and completion separately
  from the original house. Workshop construction and furnishing across reload
  are verified headlessly from inside and outside the site; occupied and
  overlapping sites are refused.
- [x] Build and walk plank paths connecting Wayfarer's house, the wheat farm,
  the workshop, storage shed and observed human house. All four connections are complete
  in the live world. Compact plans survive reload, new connections reuse
  confirmed tiles, and building/farm footprints stay protected. These behaviors
  are also verified headlessly, including furnishing beside an attached road.
- [x] Turn these individual abilities into ongoing homestead maintenance.
  Live upkeep harvested and replanted repeatedly, restocked planks and torches,
  completed construction and the human request, then waited once useful chores
  were exhausted. The loop remains active for crop growth and new requests.
- [x] Replenish the configured shared seed reserve to eight. After the human
  added irrigation, autonomous upkeep harvested again and the food chest
  contains ten wheat and ten seeds. No growth settings or resources were altered.
- [x] Add bounded surface cobblestone gathering with protected-site checks,
  reserved filler, owned excavation and immediate floor restoration. Snowy
  gathering conserves both cobblestone and dirt through reload in a GameTest;
  missing filler prevents mining. The planner offers it for missing furnace
  materials and stores the result. Live gathering collected eight cobblestone,
  restored all eight floor openings and deposited the stock. The workshop's
  furnace is built and its smelting supplied the remembered torch request.
- [x] Complete the communal workshop and verify its furnace and labeled storage
  in the play world. Torch production reuses this furnace.
- [x] Complete and furnish the storage shed. The live independent survey matches
  all 96 blueprint cells, both door blocks and zero remaining scaffold blocks.
  Both chest signs have confirmed category text.
- [x] Add asynchronous road surface decisions using terrain, snow and supplies,
  with real boardwalk and dirt-path construction. A mixed path reuses legacy
  planks, preserves stone, clears target snow and is walked across native reload
  in a GameTest. New paths retain the selected surface and per-tile materials.
- [x] Upgrade to `openai_leap` 16.0.0 and use Kev through its typed System One
  API for road decisions. Both surface choices pass against Azem; the live
  callback also returns a supported choice. Worker checks contain malformed
  answers, errors and timeouts and preserve queued work during reload quiescence.
- [x] Use asynchronous 3.5 Lightning decisions to select useful work without
  waiting for orders.
- [x] Complete concrete human requests, including crafting and supplying more
  torches, then return to background work.
- [x] Build a labeled double Drop Off chest in the storage shed at (22–23, 71, 1).
  Both connected halves and the sign are verified live. Sorting both halves,
  preserving unknown loot and continuing after reload are verified headlessly.
  Live Lightning planning selected sorting after two existing community logs
  were deposited, returned both to shared wood storage, then selected plank
  replenishment. Both input halves were empty afterward.
- [x] Add bounded smelting of supplied raw iron, copper and gold and their ores,
  with fuel/output receipts and ingot storage. Eight raw iron become eight stored
  ingots through native reload in a GameTest.
- [x] Renovate all four raised roads into recessed bottom-half slabs.
  Every connection is complete and walked. Independent live checks confirm
  all 54 unique tiles are dry bottom slabs with air above them.
- [x] Add spaced wooden fence torch posts beside the paths. All seven posts
  and torches are independently verified live, and every connection is marked
  lit. Construction, material conservation, vegetation replacement and reload
  recovery pass a GameTest.

## Priorities

1. **Organized shared storage.** Remember multiple chests and their categories,
   fetch materials from the appropriate chest, and sort gathered items into
   them. Place readable signs matching the actual categories: Wood, Stone &
   Building Supplies, Food & Seeds, Tools, and Ores & Metals. Recognize storage
   the human designates instead of assuming every nearby chest has the same use.
   Provide a labeled double Drop Off chest for exploration loot. Sort recognized
   items into shared storage and preserve unrecognized items in the input chest.
2. **Farm maintenance.** Harvest mature wheat, collect the drops, replant, retain
   enough seeds, and deposit surplus in shared storage. Leave immature crops
   alone. This should repeat as crops mature rather than finish after planting.
3. **Supply upkeep.** Maintain modest, configurable stocks of logs, planks, seeds
   and torches. Stop gathering when stocks are sufficient; switch to another
   useful chore or wait. Fetch available shared materials before seeking more.
4. **Tool replacement.** Reuse suitable tools from storage or craft replacements
   for axes and hoes. Use materials the human supplies for upgrades. Explain
   missing ingredients instead of retrying indefinitely.
5. **Communal workshop.** Build and furnish a crafting, smelting and storage
   building from a small blueprint on a suitable nearby site. Include crafting
   benches, furnaces, lighting and labeled storage. Add furnace loading,
   fueling and output collection so the smelting area is functional. Smelt
   supplied raw metals and ores in bounded batches and store the ingots; use
   these community resources for subsequent supply crafting. Basic
   construction should use available wood and stone; iron gathering stays with
   the human.
   Keep a registry of named buildings and their plans, footprints, entrances,
   purpose and completion state. Support further buildings, such as a storage
   shed, without replacing the original house plan. The asynchronous planner
   should select useful additions from available blueprints and materials.
6. **Paths.** Connect the human's house, Wayfarer's house, the farm and workshop
   with walkable paths. Verify routes from actual terrain and make useful
   improvements where navigation struggles. Extend the road network when new
   buildings are added, retain planned routes and progress, and preserve
   buildings and farmland while constructing roads.
   Let the asynchronous decision model choose supported road surfaces using
   terrain, snowfall and shared supplies. Wooden roads replace surface ground
   with bottom-half slabs; renovate the existing raised planks in place. Keep
   entrances and junctions clear, prevent snow accumulation and add torch posts
   beside the paths. Dirt paths remain a supported alternative for new connections.

## Next milestone

New user feedback takes priority over the completed raised boardwalks:

- Replace raised wooden road tiles with recessed bottom-half wooden slabs,
  replacing ground rather than adding a wall above it. Preserve buildings,
  farmland and supported connections; verify the slab height and walking.
- Add attractive torch posts beside the roads and tidy their junctions.
- Add a labeled double "Drop Off" chest in the storage shed. Sort exploration
  loot into shared storage, leave unknown items available in the input chest,
  and use supplied materials for bounded smelting and crafting chores.
- Continue farm upkeep alongside these jobs. The human has added irrigation.

All four roads are renovated and walked, with seven completed torch posts.
The independent live audit confirms 54 unique bottom slabs, clear headroom,
all posts and torches, and 277 expected building shell, door and furniture cells.
The double Drop Off chest is placed, joined and labeled in the live shed.
Sorting and supplied-metal smelting are enabled as autonomous chores. Live
sorting of two existing community logs completed without creating resources;
Lightning then selected plank replenishment. Supplied-metal smelting is verified
headlessly; the live base currently has no metal inputs to process.

This milestone is complete. Keep autonomous farm, supply, tool and Drop Off
maintenance running, prioritize human requests, and choose the next expansion
with the human when new goals are provided.

The seed reserve is met: after the human added water, natural upkeep produced
22 stored wheat and 33 stored seeds at the latest check. Keep harvesting/replanting alongside the
other jobs. Do not change growth settings or give resources to satisfy the goal.

All 50 required GameTests have passed, including the new slab roads, renovation,
torch posts, double-chest sorting and supplied-metal smelting through reload.
The full build and native navigation regression pass. Worker
regressions cover both model protocols, quiescence, malformed replies and
timeouts. Native and Lua updates continue without client restarts.

The live base has the original wood chest at (8, 71, 1), Food & Seeds at
(7, 71, -2), Tools at (9, 71, -2), Stone & Building at (10, 71, 0), and
Ores & Metals at (9, 71, 2). These are registered in Wayfarer's memory.
The updated sorting job retains eight seeds, four torches, eight navigation
dirt and one of each best working tool, depositing surplus in the appropriate
chest. Supply targets can be set through `stock_targets`; defaults are 64 logs,
32 planks, eight shared seeds and 32 stored torches. The seed target guides
harvest priority when ripe crops are available.

The surveyed workshop footprint is x=16..20, z=-12..-8, floor Y=70, with its
entrance at (15, 71, -10). The planner selected construction in the live world;
the complete shell, door, crafting bench, two chests and interior torch are
verified. The furnace at (18, 71, -11) is also built and functional. New chest
labels and their actual text are confirmed. The human house was observed at
x=9..14, z=13..19, with a north
entrance at (11, 71, 12), and is protected in the registry. The storage shed at
x=20..24, z=-2..2 has an entrance at (19, 71, 0), a Wood chest at (21, 71, -1),
a Stone & Building chest at (23, 71, -1), signs and a torch. Bottom-slab paths connect
the home entrance (4, 71, 0) to the farm (12, 71, 0), the workshop
(15, 71, -10), the human house and storage shed. Their completed route records
contain 15, 22, 18 and 22 tile positions respectively, with reusable sections. Preserve
existing builds and use any placement instructions the human provides.
The eight gathered cobblestone were used for the workshop furnace. The remembered
eight-torch request was delivered there and background chores resumed afterward.
The seed target is met. Road renovation recovers dirt and the old planks; sorting
retains the navigation and planting kit and deposits the surplus. The planting
position fix, independent chore cooldowns, sign passability and conservative
route stopping distance remain live.

## What successful behavior looks like

- Wayfarer selects a useful chore, finishes it, and checks what is needed next.
- She uses asynchronous 3.5 Lightning planning to play independently, with
  decisions grounded in current supplies, world state and available skills.
- A request for more torches results in usable torches and an explanation of
  where they were stored; background work resumes afterward. Pending requests
  remain understandable and recoverable across reloads and restarts.
- She harvests and replants the existing farm and leaves surplus in the correct
  labeled chest.
- She can find community supplies, keep tools usable, and avoid producing
  endless stockpiles.
- The workshop and connecting paths are usable and preserve existing builds.
- Missing supplies, full storage and unreachable destinations produce a clear
  explanation and bounded retries, while other available chores can continue.
- Jobs recover from supported reloads and resume by checking actual world state.
  Temporary blocks and excavations are cleaned up using recorded ownership.
- Bad scripts and rejected reloads remain contained; stability fixes support
  useful bot progress rather than becoming a separate open-ended project.

## How to work from this file

When the user says to work on `goal.md`, continue implementing this goal. Choose
the next unfinished priority, inspect the current code and world when available,
and complete a useful increment. Do not treat the existence of this file as an
instruction to start new work without a user request.

Keep this file current as work progresses: update completed items, the next
milestone, and concrete blockers or changed decisions. Distinguish implemented
capabilities from behavior verified in Minecraft. Keep it a current plan rather
than a chronological activity log. New user instructions override this plan.

Use focused regressions and the headless GameTest server to verify behavior, and
use the running dev API when live checks are useful. Prefer native and Lua hot
reloads during play. Java/JNI changes require a cold jar update: prepare and
verify the build first, install only while Minecraft is closed, then confirm the
installation before the human relaunches. Leave GUI launching to the human.
