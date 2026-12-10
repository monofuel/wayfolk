# Wayfolk Remote Actions Reference

Every action below works identically in MCP `run_action`, MCP `queue_action` (with optional `"summary"`), and Lua `bot.run_action({...})` / `bot.queue({...}, summary)`.

## Gathering, Crafting, and Farming Actions

- `harvest_trees`: `{ "action": "harvest_trees", "count"?: int (default 8), "species"?: string, "chest"?: string }`
- `mine_resource`: `{ "action": "mine_resource", "item"?: string (default "cobblestone"), "count"?: int (default 16) }`
- `craft_item`: `{ "action": "craft_item", "item": string, "count"?: int (default 1), "deliver_to"?: string }`
- `smelt_item`: `{ "action": "smelt_item", "item"?: string (default "charcoal"), "count"?: int (default 8) }`
- `tend_crops`: `{ "action": "tend_crops" }`
- `go_fishing`: `{ "action": "go_fishing", "count"?: int (default 3) }`
- `trade_villager`: `{ "action": "trade_villager", "item"?: string, "count"?: int (default 1) }`

## Building and Town Actions

- `build_building`: `{ "action": "build_building", "building": "house"|"crafting_building"|"storage_building"|"enchanting_building"|"nether_portal"|"nether_bunker"|"pasture", "x"?: int, "y"?: int, "z"?: int, "player"?: string }`
- `build_near`: `{ "action": "build_near", "building": string, "x"?: int, "y"?: int, "z"?: int }`
- `demolish`: `{ "action": "demolish", "x1": int, "y1": int, "z1": int, "x2": int, "y2": int, "z2": int }`
- `build_road`: `{ "action": "build_road", "x1"?: int, "z1"?: int, "x2"?: int, "z2"?: int }` (or `"x"`/`"z"` as destination)
- `village_road`: `{ "action": "village_road", "x"?: int, "z"?: int }` (auto-locates nearest Overworld village when omitted)
- `tidy_base`: `{ "action": "tidy_base", "radius"?: int (default 12) }`
- `light_base`: `{ "action": "light_base", "radius"?: int (default 12) }` (scans `blockLight == 0` dark spots and places torches)
- `build_farm`: `{ "action": "build_farm", "x"?: int, "y"?: int, "z"?: int }`
- `base_upkeep`: `{ "action": "base_upkeep" }`

## Nether, Endgame, and Party Co-op

- `enchant_gear`: `{ "action": "enchant_gear", "item"?: string (default "gear"), "deliver_to"?: string }`
- `light_portal`: `{ "action": "light_portal", "x"?: int, "y"?: int, "z"?: int }` (auto-finds nearest obsidian frame if coordinates omitted)
- `visit_nether`: `{ "action": "visit_nether" }`
- `scout_nether`: `{ "action": "scout_nether", "dx"?: int (default 1), "dz"?: int (default 0), "count"?: int (default 8) }`
- `barter_piglins`: `{ "action": "barter_piglins", "count"?: int (default 4) }`
- `hunt_blazes`: `{ "action": "hunt_blazes", "count"?: int (default 6) }`
- `hunt_endermen`: `{ "action": "hunt_endermen", "count"?: int (default 12) }`
- `open_end_portal`: `{ "action": "open_end_portal" }`
- `upgrade_netherite`: `{ "action": "upgrade_netherite", "item"?: string }`
- `join_party`: `{ "action": "join_party", "leader": string, "role"?: "vanguard"|"scout"|"quartermaster"|"buddy", "goal"?: "escort"|"mine_assist"|"explore"|"point_assist", "ore"?: string }`
- `leave_party`: `{ "action": "leave_party" }`
- `party_point`: `{ "action": "party_point", "leader": string, "verb"?: "dig"|"torch"|"place", "item"?: string }`

## Livestock, Survival, and Primitives

- `eat_food`: `{ "action": "eat_food", "prefer"?: string }`
- `extinguish`: `{ "action": "extinguish" }` (escape fire/lava, jump into water or pour water bucket, and eat food)
- `breed_animals`: `{ "action": "breed_animals", "species"?: "cow"|"sheep"|"chicken" }`
- `herd_animals`: `{ "action": "herd_animals", "x"?: int, "y"?: int, "z"?: int, "species"?: string }`
- `sail_boat`: `{ "action": "sail_boat", "x"?: number, "z"?: number }`
- `defend`: `{ "action": "defend" }`
- `recover_death`: `{ "action": "recover_death" }`
- `sleep_bed`: `{ "action": "sleep_bed" }` (Overworld only; refuses Nether/End)
- `goto`: `{ "action": "goto", "x": number, "y": number, "z": number, "radius"?: number (default 1.5) }`
- `come`: `{ "action": "come", "player"?: string }`
- `follow`: `{ "action": "follow", "player": string }`
- `stop`: `{ "action": "stop" }`
- `mine`: `{ "action": "mine", "x": int, "y": int, "z": int }`
- `place`: `{ "action": "place", "x": int, "y": int, "z": int, "item": string }`
- `chest_put` / `chest_take`: `{ "action": "chest_put"|"chest_take", "x": int, "y": int, "z": int, "item": string, "count"?: int (default 64) }`
