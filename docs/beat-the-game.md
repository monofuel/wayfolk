# Beat the Game Goal (Minecraft Java 1.20.1)

## Objective

Bring a Wayfolk survival companion autonomously through every Minecraft 1.20.1
progression milestone up to **locating the Stronghold and activating the End
Portal**, ready for the Ender Dragon fight.

The Ender Dragon fight itself is intentionally deferred to a final phase once
everything leading up to the open End Portal is reliable.

## Where Peaceful Mode Must End

**Blaze Rods are the hard Peaceful cutoff.**

- **Peaceful-compatible:** Overworld gathering, mining, smelting, enchanting,
  Nether portal construction, entering the Nether, Stronghold triangulation and
  End Portal activation (once Eyes of Ender exist), and Ender Pearls via an
  **Expert Cleric villager** (using a Brewing Stand generated in a village
  church).
- **Requires Easy / Normal / Hard:**
  - **Blazes** (Nether Fortress) — hostile mobs that do not spawn in Peaceful,
    even from spawners. There is no chest loot, villager trade, or barter for
    Blaze Rods or Blaze Powder in vanilla 1.20.1. You need **6–8 Blaze Rods**
    (12–16 Blaze Powder) to craft Eyes of Ender.
  - **Piglins & Endermen** — both are monster-category spawns in Java 1.20.1 and
    do not naturally spawn in Peaceful. Once Peaceful is off, Piglin bartering
    (and/or Warped Forest Endermen) becomes the fastest Ender Pearl + Fire
    Resistance supply.

All Normal-difficulty combat, Piglin, and Blaze behaviors should be verified
first in isolated `Difficulty.NORMAL` Forge GameTests while keeping the live
`wayfolk-server` on `difficulty=peaceful` until ready to switch.

## Key Nether Mechanics (1.16+ / 1.20.1)

- **Piglin gold armor rule:** Wearing **at least one piece of gold armor**
  (prefer golden boots or helmet so higher-value chest/legs stay diamond/iron)
  keeps adult Piglins neutral. Wayfolk already supports this via `preferGold` in
  `equipBestArmor` and `Survival.isNeutralNow`.
- **Piglin aggro triggers even in gold armor:** Attacking a Piglin, mining gold
  ore / gold blocks / gilded blackstone nearby, or opening/breaking any chest,
  barrel, shulker box, or hopper near them turns them hostile. **Piglin Brutes**
  (in Bastion Remnants) always attack regardless of gold armor.
- **Piglin bartering:** While neutral (in gold armor), throwing or using a
  `gold_ingot` near an adult Piglin makes it inspect the ingot (~6s) and drop
  random loot, including **Ender Pearls**, **Fire Resistance potions** (drinkable
  and splash), obsidian, gravel, and string.
- **Beds explode outside the Overworld:** Never use beds in the Nether or End
  (already enforced in `sleep_bed` and `Survival.sleepInBed`).

## Progression Roadmap

| Stage | Goal | Peaceful? | Status |
|---|---|---|---|
| 1. Overworld base & tools | Wood, stone, iron, diamond tools/armor, bow, shield, food, storage | Yes | **Done** |
| 2. Enchanting & gear prep | Enchanting building (15 bookshelves), enchanted diamond armor/tools | Yes | **Done** |
| 3. Nether Portal | Obsidian frame, flint and steel ignition, safe round-trip entry | Yes | **Done** (`nether_portal`, `light_portal`, `visit_nether`) |
| 4. Nether & lava hazard safety | Crouch-edge protection, flee/block flowing lava, Nether bridging, fortress scouting | Yes | **Done** (`cliffDirMask`, `scout_nether`) |
| 5. Ender Pearls & Fire Resistance | Primary: Enderman farming (`hunt_endermen`) + Piglin bartering (`barter_piglins`, gold armor + gold ingots for Pearls & Fire Resistance). Peaceful Cleric trading is low priority. | **No (Normal)** | **Done (GameTest-verified)** |
| 6. Nether Fortress & Blaze Rods | Locate `nether_bricks` fortress, drink Fire Resistance, shield/bow Blaze combat, collect 6–8 `blaze_rod` | **No (Normal)** | **Done (`hunt_blazes`, GameTest-verified)** |
| 7. Eyes of Ender | Craft 12–16 `ender_eye` from Blaze Powder + Ender Pearls | Yes | **Done** (`craft_item`) |
| 8. Stronghold discovery | Throw `ender_eye`, track `EyeOfEnder` flight vector from two spots to triangulate `(x, z)` | Yes | **Done (`open_end_portal` + `triangulateRays`)** |
| 9. Open End Portal | Break Silverfish spawner, fill empty `end_portal_frame[eye=false]` with `ender_eye` until portal activates | Yes (spawner in Normal) | **Done (`open_end_portal`, GameTest-verified)** |
| 10. Ender Dragon *(deferred)* | End arrival platform bridging, End Crystal destruction, Dragon perch/bow combat | **No (Normal)** | **Deferred** |

## Implementation Milestones & Verification Plan

### Milestone A — Nether & Lava Safety (Stages 4)
- Add crouch-at-cliff-edge movement guard and active fleeing/blocking when
  adjacent to flowing lava.
- Record the Overworld and Nether portal coordinates in bot memory on entry so
  the bot can always navigate back to its home portal.
- Add bounded cobblestone/netherrack bridging across small gaps/lava pools.
- **Test:** Deterministic Forge GameTest with lava overhang + cliff gap + return
  to portal without falling or burning.

### Milestone B — Ender Pearls & Fire Resistance (Stage 5)
- **Piglin bartering skill:** Verify gold armor equipped (`preferGold`), toss
  `gold_ingot` near a neutral adult Piglin (avoiding Brutes and chests), wait
  for the barter drop, and collect Ender Pearls and Fire Resistance potions.
- **Cleric trading upgrade:** Allow `trade_villager` to level up a Cleric
  villager to Expert and trade emeralds for Ender Pearls (Peaceful fallback).
- **Test:** Forge GameTest verifying Piglin bartering drops pickup in
  `Difficulty.NORMAL` with gold boots equipped (zero Piglin aggro).

### Milestone C — Nether Fortress & Blazes (Stage 6)
- Extend Nether exploration to search for `nether_bricks` / `nether_brick_fence`
  structures and Blaze spawners.
- Pre-fight prep: drink Fire Resistance potion if carried, equip shield + bow +
  food, and engage Blazes at medium range while dodging fireballs and retreating
  on low HP.
- **Test:** `Difficulty.NORMAL` Forge GameTest in a synthetic Nether Brick arena
  with Blazes and a Wither Skeleton; bot drinks Fire Resistance / uses shield &
  bow and collects `blaze_rod`.

### Milestone D — Stronghold Triangulation & End Portal Activation (Stages 8–9)
- Expose `EyeOfEnder` entity position/velocity in the snapshot or query layer so
  the bot can throw an Eye of Ender, record its flight heading from two points
  ~100–200 blocks apart, and solve the 2D line intersection.
- Safe vertical descent (`staircase` or 2×1 shaft, never straight 1×1 drop)
  until hitting `stone_bricks` / `mossy_stone_bricks`, then breadth-first room
  search for `end_portal_frame`.
- Break the Silverfish spawner in the portal room, place a bed + chest in the
  adjacent hallway, and right-click each `end_portal_frame[eye=false]` with
  `ender_eye` until `end_portal` blocks ignite.
- **Test:** Forge GameTest with a partial End Portal frame (2–3 empty eyes) +
  Silverfish spawner; bot clears spawner, fills remaining frames, and verifies
  `Blocks.END_PORTAL` activates.
