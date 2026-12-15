# Wayfolk Lua Sandbox & `bot.*` API Reference

All Lua snippets (`run_lua`) and reflexive policies (`policy.lua` / `replace=true`) execute in a sandboxed Lua 5.3 environment backed by the unified Nim survival engine. Tables returned from `run_lua` are serialized as JSON automatically.

## Lua Sandbox Globals

### World State Globals

The engine refreshes these globals before every tick and every `run_lua` call:

- `me` (table): current bot state:
  - Position & velocity: `me.x`, `me.y`, `me.z`, `me.vx`, `me.vy`, `me.vz`, `me.yaw`, `me.pitch`
  - Identity & vitals: `me.id`, `me.name`, `me.displayName`, `me.health`, `me.mining`, `me.slot`, `me.onGround`, `me.blocked`
  - Threat & sleep flags (20 Hz): `me.threatDist`, `me.threatPresent`, `me.threatCreeper`, `me.threatSwelling`, `me.canSleepNow`, `me.nonOverworld`
  - Look & open container: `me.look` (`{x, y, z, block, face}` or `nil`), `me.container` (array of `{slot, item, count}` or `nil`)
- `inventory` (array): non-empty carried slots, each `{slot, item, id, count}` (use `bot.count("cobblestone")` for quick totals).
- `players` (array): nearby players with `{id, name, x, y, z, yaw, pitch, health, ...}`.
- `drops` (array) & `dropsComplete` (bool): nearby dropped item entities.
- `tick` (int) & `wallClock()` (float seconds): simulation tick and monotonic clock.

### Blocks, Memory, Chat, and Tick Inputs

- `blocks`: local 9x5x9 snapshot around the bot (`dx, dz` in `-4..4`, `dy` in `-2..2`):
  - **Relative offsets:** `blocks.at(dx, dy, dz)` (block id), `blocks.solid(dx, dy, dz)` (bool), `blocks.name(dx, dy, dz)` (short name).
  - **World coords (within 4 blocks of `me`):** `blocks.world_at(x, y, z)`, `blocks.world_solid(x, y, z)`, `blocks.world_name(x, y, z)`. All return `nil` outside the 9x5x9 box.
  - Registry helpers: `blockName(id)`, `itemName(id)`, `blockId(name)`, `itemId(name)`.
- `memory`: persistent per-bot JSON KV store (`memory.get(key)`, `memory.set(key, value)`, `memory.delete(key)`, `memory.all()`).
- `persona`: per-bot personality controls (`persona.get()`, `persona.set("tsundere"|"random"|"default"|custom)`, `persona.list()`).
- `recallMemories([maxCount])`: returns an array of cached player-taught memory facts (`"key: value"`) without disk I/O.
- `say(text)`, `remoteSay(text, [recipient])`, `reply(hint, prompt, ...)`, `log(msg)`, `status(text)`.
- Low-level tick inputs (used in `update()`, not needed when using `bot.*` tasks): `move(forward, strafe)`, `look(yaw, pitch)`, `lookAt(x, y, z)`, `jump(bool)`, `sprint(bool)`, `sneak(bool)`, `mine(bool)`, `use(bool)`, `selectSlot(slot)`, `deposit(slot, count)`, `withdraw(slot, count)`, `craft(recipeId)`, `swapSlots(a, b)`. Note: there is no global `place()` function; use `bot.place_block(x, y, z, item)`.

## `bot.*` Movement and Block Primitives

Coordinates `x, y, z` are always passed BEFORE item names. Note: `bot.*` action functions **start an asynchronous multi-tick Nim task** and return `true` immediately when queued — they do not finish on the same line of Lua; inspect `bot.task()` or `blocks.world_name(x, y, z)` on a subsequent call after a tick or two to confirm completion.

- `bot.goto_pos(x, y, z, [radius])` -> `bool`: walk to `(x, y, z)` within `radius` (default `1.5`).
- `bot.follow(playerName)` -> `bool`: continuously follow the named player.
- `bot.stop()` -> `bool`: stop the active Nim task immediately.
- `bot.cancel_all()` -> `bool`: stop active task, clear SQLite FIFO queue, and cancel background async jobs.
- `bot.mine_block(x, y, z)` -> `bool`: walk to and mine the block at `(x, y, z)`.
- `bot.place_block(x, y, z, item)` -> `bool`: walk near `(x, y, z)` and place carried `item` (e.g. `bot.place_block(-6, -60, 8, "cobblestone")`).
- `bot.use_item_at(x, y, z, item)` -> `bool`: walk within reach, aim at `(x, y, z)`, and use held `item` (e.g. `bucket`, `flint_and_steel`).
- `bot.drop_item(item, [count])` -> `bool`: toss up to `count` (default `64`) of carried `item`.
- `bot.chest_put(x, y, z, item, [count])` -> `bool`: deposit carried `item` into the chest at `(x, y, z)`.
- `bot.chest_take(x, y, z, item, [count])` -> `bool`: withdraw `item` from the chest at `(x, y, z)`.

## `bot.*` Survival Skills and Building

### Gathering, Crafting, and Building

- `bot.harvest_trees([count], [species], [chestHint])` -> `bool`: chop natural trees, replant saplings, deposit logs.
- `bot.mine_resource([item], [count])` -> `bool`: mine stone, coal, iron, diamond, obsidian, etc. (defaults `"cobblestone"`, `16`).
- `bot.craft(item, [count], [deliver_to])` -> `bool`: craft `item` (pulling ingredients from ordinary chests).
- `bot.smelt(item, [count])` -> `bool`: smelt in a nearby furnace in the background.
- `bot.tend_crops()` -> `bool`: harvest mature crops, replant, store surplus.
- `bot.build(kindOrCells, [x, y, z | anchor_player])` -> `bool`: build `"house"`, `"crafting_building"`, `"storage_building"`, `"enchanting_building"`, `"nether_portal"`, `"nether_bunker"`, `"pasture"`, or a custom cell array `{{dx=0, dy=0, dz=0, item="cobblestone"}, ...}`.
- `bot.build_near(kind, x, y, z)` -> `bool`: pick a clean open site near `(x, y, z)` and build `kind`.
- `bot.demolish(x1, y1, z1, x2, y2, z2)` -> `bool`: dismantle placed building blocks inside the box (never trees).
- `bot.build_road(x1, z1, x2, z2)` -> `bool`: build a 2-wide road (with cobble water bridges & torches) between `(x1, z1)` and `(x2, z2)`.
- `bot.village_road([x], [z])` -> `bool`: locate the nearest Overworld village (or use `x, z`) and build a lit connecting road with bridges.
- `bot.tidy_base([radius])` -> `bool`: fill stray 1-2 block surface pits around base while protecting buildings, crops, water, and mines.
- `bot.build_farm(x, y, z)` -> `bool`: build a proper 9x9 irrigated, lit crop farm (up to 80 hydrated tiles around center water, auto-surveying an open site, digging/watering center, gathering grass seeds if short, and placing perimeter torches) near `(x, y, z)`.
- `bot.base_upkeep()` -> `bool`: label chests, expand storage, replenish tools.

### Enchanting, Nether, and Livestock

- `bot.enchant_gear([target], [deliver_to])` -> `bool`: enchant gear/armor/tools using enchanting table, lapis, and XP.
- `bot.light_portal([x, y, z])` -> `bool`: ignite nearest (or specified) Nether portal frame with `flint_and_steel`.
- `bot.visit_nether()` -> `bool`: enter nearest lit Nether portal, step clear, and return.
- `bot.breed_animals([species])` -> `bool`: breed eligible livestock and shear sheep.
- `bot.herd_animals(x, y, z, [species])` -> `bool`: lure livestock to `(x, y, z)`.
- `bot.trade_villager([item], [count])` -> `bool`: trade with a nearby adult villager.
- `bot.go_fishing([count])` -> `bool`: fish in open water and store catches.
- `bot.sail_boat(x, z)` -> `bool`: cross water by boat toward `(x, z)`.

### Combat, Endgame, and Party Co-op

- `bot.defend()` -> `bool`: kite/fight nearby hostile mobs, auto-eat food/golden apples, or retreat safely.
- `bot.eat_food([prefer])` -> `bool`: eat the best carried safe food item (or preferred food such as `"golden_apple"`).
- `bot.recover_death()` -> `bool`: return to last death site, collect gear, re-equip armor.
- `bot.sleep_bed()` -> `bool`: sleep in a nearby Overworld bed (refuses Nether/End).
- `bot.scout_nether([dirX], [dirZ], [maxSteps])` -> `bool`: scout for Nether Fortresses (`nether_bricks`) while safely sneak-bridging gaps/lava.
- `bot.barter_piglins([count])` -> `bool`: equip gold armor, toss `gold_ingot` to neutral adult Piglins, and collect barter drops.
- `bot.hunt_blazes([count])` -> `bool`: drink Fire Resistance if carried, equip shield/bow/armor, hunt Blazes, and collect `blaze_rod`.
- `bot.hunt_endermen([count])` -> `bool`: hunt nearby Endermen and collect `ender_pearl`.
- `bot.open_end_portal()` -> `bool`: break Silverfish spawner & fill empty End Portal frames with `ender_eye`, or triangulate the Stronghold via two Eye-of-Ender throws.
- `bot.upgrade_netherite([item])` -> `bool`: upgrade diamond armor or tool to Netherite at a nearby Smithing Table (preserving enchantments).
- `bot.join_party(leader, [role], [goal], [ore])` -> `bool`: join `leader`'s RPG party in shoulder formation (`role`: `"vanguard"`/`"scout"`/`"quartermaster"`/`"buddy"`, `goal`: `"escort"`/`"mine_assist"`/`"explore"`/`"point_assist"`).
- `bot.leave_party()` -> `bool`: leave the active party.
- `bot.party_point(leader, [verb], [item])` -> `bool`: act on the exact block `leader` is looking at (`"dig"`, `"torch"`, `"place"`).
- `bot.extinguish()` -> `bool`: escape lava/fire, jump into nearby water or pour/scoop a carried `water_bucket`, and eat food or drink Fire Resistance.
- `bot.light_base([radius])` -> `bool`: scan nearby spawnable `blockLight == 0` tiles and place carried torches (reporting open doors too).

## `bot.*` State, Queue, and Action Dispatch

- `bot.task()` -> table `{kind, status, active, ok, message, suspended}` describing the active Nim task (`kind == "tkNone"` when idle).
- `bot.queued()` -> array of `{id, summary, payload}` in FIFO order from SQLite.
- `bot.jobs()` -> array of active background async jobs `{id, kind, output, loaded, collected, x, y, z}` (e.g. furnaces).
- `bot.count(itemOrPattern)` -> integer count of matching carried items (e.g. `bot.count("cobblestone")`, `bot.count("_log")`).
- `bot.queue(actionTable, [summary])` -> `bool`: enqueue a JSON-compatible action table onto SQLite FIFO (e.g. `bot.queue({action="base_upkeep"}, "upkeep")`). Takes a **single table**, not varargs.
- `bot.run_action(actionTable)` -> `(ok, message)`: immediately dispatch the unified JSON action handler (e.g. `bot.run_action({action="build_road", x1=0, z1=0, x2=10, z2=0})`). Takes a **single table**, not varargs.

## Reflexive Policy Callbacks (`policy.lua`)

When replacing a bot's reflexive policy via `run_lua` with `replace=true` (or `set_lua_policy`), the engine calls these exact global Lua functions when defined:

- `update()` — called at 20 Hz (every server tick) after Nim advances the active task; use for lightweight threat/sleep reflexes, never heavy loops.
- `on_chat(senderId, sender, text, key, recipient, actor)` — called on player chat (6 positional args, NOT a single table).
- `on_agent_action(turnKey, choice, args)` — called when the local LLM picks a `game_action`.
- `on_agent_reply(turnKey, replyObj)` — called when a local LLM chat turn finishes.
- `on_task_done(kind, ok, message)` — called when a Nim task completes (`kind` string, `ok` bool, `message` string).
- `on_damage(amount)` — called when the bot takes damage (`amount` float).
- `on_query(id, reply)` — called when an async `query.*` request completes (`query.findBlocks`, `query.region`, `query.inspect`, `query.survival`, `query.livestock`, `query.inventory`, `query.recipe`, `query.path`).
