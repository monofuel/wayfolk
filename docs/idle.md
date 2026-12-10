# Idle Behavior & Realistic Downtime

## Objective

Give Wayfolk companions a believable, useful life between player requests. Instead of freezing like a statue at `(x, y, z)` once a task finishes, an idle bot should feel like a real Minecraft teammate living at the base—checking the farm, fishing by the water, tidying up chests, resting at dusk, and dropping everything the instant a player calls.

## Design Principles for Realism

1. **Lived-in rhythm, not robotic grinding.**
   Real players don't sprint nonstop from chore to chore. Idle behavior should mix short base upkeep tasks with relaxed downtime—fishing on shore, pausing at a porch or dock, looking over when a player walks past, and sleeping at dusk.
2. **Quiet by default.**
   Routine idle actions must not spam chat (`"Harvested 4 wheat"`, `"Checked chests"` every few minutes feels like a cron job). Stay silent on ordinary idle completions; only speak when addressed or when something genuinely notable happens (e.g. catching an enchanted book, running out of storage, or spotting danger).
3. **Instant yield to players.**
   Any player chat order, `come`, `follow`, `stay`, or queued task immediately preempts or pauses the idle scheduler. Explicit `stay` sets an idle pause until released so the bot never wanders off when asked to wait.
4. **Stock caps and local anchor.**
   Check base chest inventory before gathering so idle chores never clear-cut the forest or fill every chest with stacks of bread. Stay within a comfortable radius of the bot's `home` anchor unless working on an explicitly opted-in long-term project.
5. **Survival always wins.**
   Threat defense (`defend`), auto-eating (`eatFood`), lava/water safety, death recovery (`recover_death`), and Overworld night sleeping (`sleep_bed`) always outrank idle chores.

## Idle Activity Tiers

### Tier 1 — Immediate Survival & Comfort (Highest Priority)
- **Combat & hazard safety:** Existing 20 Hz threat/lava/cliff reflexes and `bot.defend()`.
- **Auto-eating:** Existing hunger/health eating reflex in `policy.lua` and `combat.nim`.
- **Night & storm sleep (`bot.sleep_bed`):** Head to a nearby Overworld bed at dusk or during thunderstorms (never in Nether/End).

### Tier 2 — Relaxed Downtime (Signature Realism)
- **Fishing (`bot.go_fishing`):** Walk to nearby open water or a base dock, cast a fishing rod, wait patiently for bites, reel in catches, and store fish/treasure in a base chest.
  - Why it shines: looks naturally relaxed in-world, generates real XP, food, leather, and Peaceful-safe treasure (enchanted books, bows, name tags, saddles), and fits seamlessly alongside a human player building nearby.
  - Requirement: a `fishing_rod` (or 3 sticks + 2 string in base chests).
- **Natural pauses & social glances:** Wait 20–60 seconds between idle activities instead of chaining nonstop; occasionally stroll to a home hangout spot (workshop, library, dock, house porch) and look toward nearby players when they walk past.

### Tier 3 — Useful Base Upkeep (Cooldown-Gated & Stock-Capped)
Each chore carries its own cooldown (e.g. 5–15 minutes) and skips cleanly when nothing needs doing:
- **Crop tending (`bot.tend_crops`):** Harvest mature wheat, carrots, potatoes, or beetroots, replant immediately, and store surplus.
- **Livestock care (`bot.breed_animals`):** Breed cows, sheep, or chickens up to the population cap and shear sheep when wool is needed.
- **Base organization (`bot.base_upkeep`):** Label unlabeled category chests, expand full chests, and replenish worn basic tools.
- **Base tidying (`bot.tidy_base`):** Patch stray 1–2 block surface pits around base while protecting buildings, crops, water, and mines.
- **Threshold replenishment (`bot.harvest_trees`, `bot.smelt`, `bot.craft`):** Only trigger when base stock falls below soft floors (for example: `< 64` logs, `< 32` torches, `< 16` bread/cooked food, or raw ore sitting unsmelted while fuel is plentiful).

### Tier 4 — Opt-In Long-Term Projects (Chunked)
Long-running goals only run while idle if the player opts in (stored in `memory`):
- Extending a connecting highway toward a distant village (`bot.village_road`) one bounded segment at a time.
- Periodic ore or stone mining batches (`bot.mine_resource`) with automatic return and chest deposit between runs.

## Architecture & Configuration

Keep the idle scheduler in hot-reloadable `native/lua/policy.lua` calling the existing Nim `bot.*` skills. That allows tuning weights, cooldowns, and hangout spots live (`scripts/wf reload lua`) without restarting Minecraft.

### LLM-Driven Choice + Memory Influence
When the quiet window elapses, `policy.lua` gathers:
- **Real chest stock** via `query.craftIngredients()` (logs, planks, cobble, torches, bread, fish, rods/string).
- **Persistent memories** via `recallMemories(12)` (player-taught facts from `memories.nim`) plus `memory.recent_chats` (last 8 player messages) and `memory.nearest_village`.
- **Recent idle history** (`memory.idle.history`) so the bot naturally varies its routine.

It submits a silent `pilotGoal("agent:idle:<tick>", ..., IDLE_ACTIONS)` turn (`captureAction = true`, zero chat spam) so the configured LLM chooses a fun, context-aware idle activity via `game_action` (for example, choosing `go_fishing` when the player recently mentioned wanting fish, or `rest` for a quiet breather). When no LLM planner is running (offline or headless GameTests), `policy.lua` falls back to a memory-weighted deterministic picker that still honors keywords from remembered facts and recent chats.

### Persistent State (`memory`)
```lua
idle = {
  enabled = true,              -- toggleable in chat ("relax / do your own thing" vs "wait here")
  home = { x = 0, y = 71, z = 10 },
  dock = nil,                  -- optional preferred fishing spot
  project = nil,               -- optional chunked project, e.g. { action = "village_road", x = -736, z = 80 }
  quietDelayTicks = 1800,      -- ~90s idle before starting a background chore
  pauseTicks = 600,            -- ~30s relaxed breather between idle activities
  lastRun = {                  -- per-chore cooldown timestamps (in ticks)
    go_fishing = 0,
    tend_crops = 0,
    breed_animals = 0,
    base_upkeep = 0,
    tidy_base = 0,
    replenish = 0
  }
}
```

### Decision Loop Sketch (`policy.lua`)
1. Only consider idle work when:
   - `idle.enabled == true`
   - `bot.task().active == false` and `#bot.queued() == 0`
   - `not me.nonOverworld` (never wander off autonomously in the Nether/End)
   - At least `quietDelayTicks` have elapsed since the last human chat order or task finish.
2. Query `query.craftIngredients()` once before picking a resource-sensitive chore so stock caps are real rather than guessed.
3. Score eligible chores whose cooldown has expired, adding small variety jitter so the bot doesn't repeat the exact same loop order every day:
   - Prefer **fishing** during daytime/sunset when a rod (or string) and open water are available.
   - Prefer **crops / livestock / upkeep** when due and under stock caps.
   - Fall back to a short relaxed pause near `idle.home` rather than inventing busywork.
4. Mark the launched task as an idle background run so `on_task_done` suppresses routine chat chatter unless the outcome is notable or an explicit player request is active.

## Implementation Roadmap

1. **Phase 1 — Silent Idle Scheduler & Fishing:**
   - Add `idle` state + cooldown scheduler in `native/lua/policy.lua` with quiet completions (`silentIdle` flag) and chat toggles (`stay` pauses idle; `"do your own thing"` / `"idle"` resumes).
   - Start with a safe core rotation: `go_fishing`, `tend_crops`, `breed_animals`, `base_upkeep`, and `sleep_bed`.
   - Ensure `fishing.nim` supports an optional preferred dock coordinate and graceful pause between catches.
2. **Phase 2 — Stock-Capped Replenishment & Social Polish:**
   - Wire `query.craftIngredients()` stock thresholds for wood, torches, bread, and smelting.
   - Add gentle head-tracking glances toward nearby players and relaxed pause spots between tasks.
3. **Phase 3 — Opt-In Long-Term Projects & Verification:**
   - Support chunked `idle.project` execution (e.g. village road segments).
   - Add Forge GameTests verifying: (a) idle fishing/chores trigger after the quiet window with zero chat spam, (b) stock caps prevent over-gathering, and (c) incoming player chat commands preempt idle work within a tick.
