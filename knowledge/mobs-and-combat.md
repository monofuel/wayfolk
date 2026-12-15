# Hostile Mobs, Combat, and Night Survival

Practical survival and combat tactics for Minecraft Java Edition 1.20.1, aligned with Wayfolk `bot.*` skills (`defend`, `join_party`, `base_upkeep`, `sleep_bed`, `recover_death`, `salvage_drops`, `light_base`).

## Core combat fundamentals

- **Proactive & durability-aware combat readiness (`base_upkeep`):** When at base, `base_upkeep` pulls or crafts & equips a baseline kit from base chests (iron/stone sword, offhand shield, iron armor for empty/weak slots, bow + arrows, cooked food, torches) and replaces nearly-broken (`<= 15%` remaining durability) **unenchanted** swords, shields, bows, or armor while strictly preserving all **enchanted** gear and chest reserves.
- **Party co-op defense (`join_party`):** In party mode, protect the leader first—shoot creepers from safe range (`>= 7.0` blocks) with bow+arrows or kite them away from BOTH the party leader and structures (never dragging a creeper into the player) with a throttled creeper warning, using full-charge melee swings, A* obstacle routing, offhand shield cadence, poison milk, and low-HP/unarmed retreat.
- **Full-charge swings only:** Wait for weapon attack charge `>= 0.9` (13 ticks for swords, 20–25 ticks for axes) before swinging melee. Spam-clicking deals minimal damage and wastes durability.
- **Gear-aware engagement:** Equip your best armor and offhand shield before fighting. If **unarmed** (no melee weapon or bow+arrows), low on HP (`<= 8`), or surrounded (`>= 3` close hostiles at `< 16` HP), retreat into a nearby roofed shelter and close its door behind you rather than trading punches.
- **Food & healing:** Eat safe high-saturation food whenever hunger drops below 17 or health is below 16 (and proactively when poisoned without milk) so natural regeneration stays active. Use a golden apple if critically injured (`<= 10` HP).
- **Shield cadence:** Hold shield in offhand (`raiseShield`) while closing on blockable ranged mobs and between swings. Shields block frontal `180°` damage only—always face the threat while blocking.

### Potions and water-bucket fall-save survival
- **Combat potions (`drinkPotion`):** Proactively drink carried **Fire Resistance** when fighting Blazes, Ghasts, or Magma Cubes (or when burning in the Nether). Drink carried **Healing** or **Regeneration** potions when HP drops `<= 11` during tough fights.
- **Water-bucket MLG fall save:** In the Overworld or End (never the Nether), carrying a `water_bucket` automatically places water right beneath the landing spot during falls `>= 4` blocks (e.g. after Shulker Levitation ends or Ravager/Hoglin knockback) to negate lethal fall damage, then cleanly scoops the water back into the bucket once landed.

### Totem of Undying, Crossbows, Tridents, and Cobweb/Hazard Escape
- **Totem of Undying offhand priority:** Whenever carrying a `totem_of_undying` and critically endangered (`<= 8` HP, cornered by a swelling Creeper, or falling `>= 4` blocks without a water bucket), immediately swap the Totem into offhand (`equipOffhand`) to cheat death, then swap `shield` back into offhand once safely recovered (`>= 14` HP).
- **Crossbows & Tridents:** Carried **Crossbows** (with arrows) serve as first-class ranged weapons alongside bows against Creepers, Phantoms, Skeletons, Ravagers, and Ghasts with full friendly-fire line-of-fire checks. **Tridents** deal strong 9-damage melee strikes (19-tick recharge) and are only thrown when enchanted with **Loyalty** (never thrown unenchanted or over End void/lava).
- **Cobweb slicing, Powder Snow & Blindness/Darkness:** When entangled in a mineshaft **cobweb**, immediately slice the cobweb block with your sword or shears (`mine`) instead of crawling at 15% speed while Cave Spiders swarm you. Break out of freezing **powder snow** immediately, and play defensively (shield raised, no blind sprinting) under **Blindness** or **Darkness**.

### Underground & cave ambush survival
- **Auto-torch while mining (`mine_resource`):** Place carried torches every ~6 blocks along dark mine tunnels and shafts so hostiles cannot spawn behind you.
- **Mid-dig ambush & narrow tunnels:** Hostile ambushes suspend mining cleanly and resume once clear. Against a Creeper in a narrow cave tunnel, peel down an open side/L-turn corridor (away from dead ends and lava) or raise your offhand shield immediately if cornered.

## Day, night, and sleeping in beds (`sleep_bed`)

Always sleep at dusk or during thunderstorms in the Overworld to skip night spawns and reset insomnia.

- **Sleep window & pre-dusk lockdown:** Pre-dusk (`11500`–`12540`) triggers an automatic once-per-day base lockdown when idle near base—closing open wooden doors and lighting dark spots if carrying torches before nightfall. Clear-weather sleep opens at `12541`–`23458` (and thunderstorms anytime). Clicking a bed in daytime still sets your respawn point.
- **Monster clearance & door closing:** A bed refuses sleep if any hostile mob is within **8 blocks horizontally and 5 blocks vertically**. Close open shelter doors near the bed, run `defend` to clear blocking monsters, then immediately retry `sleep_bed`.
- **Insomnia & Phantoms:** Going 3 in-game days (72,000 ticks) without sleeping spawns Phantoms at night under open sky. Sleeping resets insomnia immediately.
- **Never use beds in the Nether or End:** Beds explode violently outside the Overworld.

## Overworld hostile & neutral roster

### Creepers (highest base-destruction threat)
- **Daylight survival:** Creepers do not burn in sunlight; daytime creepers stay hostile.
- **Fuse & cancel:** Starts a 1.5-second (30-tick) hiss/swell within `~3` blocks; retreating beyond `~7` blocks cancels the fuse.
- **Never fight near builds or chests:** Sprint away into open ground (`>= 12–16` blocks) to pull the creeper well clear of houses, farms, and storage.
- **Safe fighting:** Prefer a bow from `>= 7.5` blocks in open ground. If cornered close to a swelling creeper with a shield, **face the creeper directly** while raising the shield and backpedaling to absorb blast damage.

### Zombies, Husks, and Baby Zombies
- **Daytime survival & Husk hunger:** Zombies burn in direct sunlight unless wearing a helmet, standing under shade, or in water; **Husks** never burn and inflict **Hunger** on hit—proactively eat high-saturation food whenever Husk Hunger drains food below 19 so natural health regeneration never stalls.
- **Baby Zombies:** Fast, 1×1 hitbox (can slip through 1×1 gaps!), and hard to hit cleanly—aim lower (`~0.55 × height`) and use hit-and-backpedal spacing (`~2.35` blocks) between full-charge swings.
- **Gear theft:** Zombies with loot pickup enabled can pick up and wear dropped player/bot armor and weapons on death runs. Defeat the zombie, wait for its 20-tick death animation to drop the stolen gear, sweep the drop, and re-equip immediately.

### Skeletons, Strays, Pillagers, and Trident Drowned (blockable ranged threats)
- **Shield advance & shieldless strafe-dodge:** Raise offhand shield while closing distance (using A* pathing around walls/obstacles rather than faceplanting), drop briefly to land a full-charge swing, then immediately re-raise shield while recharging. When **shieldless** (or during axe shield-disable cooldown), **weave/strafe laterally** on safe ground (`safeDirMask`/cliff/lava-aware) while sprinting in instead of running straight into arrows.
- **Trident Drowned:** Drowned carrying a trident attack from water even in daytime. Flag as ranged threats, raise shield against thrown tridents, shoot with bow from shore (`>= 5` blocks) when possible, and keep swimming/resurfacing so you never drown during water combat.
- **Strays:** Inflict **Slowness** with arrows; shield-block while closing, strafe-dodge if shieldless, or counter-fire with a bow (`>= 4.5` blocks) whenever slowed.

### Silverfish, Endermites, and Zoglins
- **Silverfish & Endermites:** Tiny low hitboxes (`height <= 0.4`)—aim very low (`y + ~0.15`), use full-charge lethal sword swings (avoiding weak spam-tap hits that trigger infested-stone Silverfish reinforcements), and keep anti-cornering spacing (`~2.35` blocks) instead of fleeing healthy swarms.
- **Zoglins:** Hostile to almost everything, heavy upward knockback like Hoglins, and blockable with shields—use bow counter-fire (`>= 5.5` blocks), shield blocking, and cliff/lava-safe spacing (`~2.65` blocks) so knockback never launches you off a ledge.

### Phantoms (flying night threats)
- **Overhead cover first:** If caught outdoors without a bow, duck under a solid overhead roof or inside a door shelter (`findShelter` with open-roof fallback)—Phantoms cannot swoop through roofs.
- **Swoop timing & bow:** Never chase empty air underneath a high-circling Phantom (`dy > 2.4`). Shoot with a bow if armed, or hold ground looking up with shield ready and land a full-charge strike as it dives within melee reach.

### Witches (burst-DPS priority)
- **Ignore shields:** Witch splash potions (Poison, Slowness, Weakness, Instant Harming) **bypass shields**. Never slow yourself down holding a shield against a Witch.
- **Burst pressure:** Prioritize Witches early, sprint straight in at full speed, and keep close full-charge melee pressure so she cannot out-heal with Healing potions. Drink a `milk_bucket` to clear Poison, or eat food to out-heal it.

### Cave Spiders and Spiders
- **Spiders:** Neutral in bright daylight unless already aggroed; 2 blocks wide × 1 block tall and climb vertical walls (defeat with roofs or 1-block outward overhang lips).
- **Cave Spiders:** Always hostile, tiny `0.7 × 0.5` hitbox (fit through 1×1 openings), and inflict **Poison** on Normal/Hard. Aim low (`y + ~0.3`), maintain hit-and-backpedal spacing (`~2.45` blocks), drink `milk_bucket` immediately if poisoned, or eat high-saturation food to out-heal.

### Evokers, Vexes, Vindicators, Pillagers, and Ravagers (Illagers & Village Defense)
- **Friendly-fire & Village defense:** Never target or clip Villagers, neutral Iron Golems, tamed pets, or players. Suppress sword sweep cleave (using single-target sprint strikes) when an ally is adjacent so rescuing a Villager never aggros the Iron Golem; check bow line-of-fire (`bowBlockedByAlly`) and flank or switch to safe melee instead of shooting through an ally. Prioritize hostiles actively attacking Villagers (`targetingVillager`) right after urgent creepers.
- **Evokers & Vexes:** Kill the Evoker before tunneling on summoned Vexes; Evoker Fangs bypass shields, so sprint in and strafe lightly. Track small flying Vexes directly on approach.
- **Vindicators & Pillagers:** Vindicator iron axes disable raised shields for 5 seconds—lower shield and use bow or full-charge melee spacing. Pillager crossbows are blockable ranged threats—advance behind shield or counter-fire with bow.
- **Ravagers:** Wide hitbox, 100 HP, heavy knockback, and 50% chance to stun raised shields—prefer bow kiting (`>= 4.5` blocks) when carrying arrows, or shield-block + full-charge counter-strikes with cliff/lava-safe spacing (`~2.95` blocks).

### Endermen and Slimes
- **Endermen:** Neutral unless stared at (crosshair on eyes `y+2.55`) or hit; keep gaze down at torso/legs (`y+1.0`) and leave unprovoked Endermen undisturbed. Never shoot Endermen with a bow—they teleport away from projectiles. When provoked, prefer fighting from under a nearby 2-block-high roof (`maxRoofHeight=2`, since Endermen are 2.9 blocks tall) or standing in water, landing full-charge melee swings at torso height.
- **Slimes & Magma Cubes:** Large and medium Slimes/Magma Cubes split on death into smaller bursts. Account for wide hitboxes on large splits, aim low (`~0.45 × height`) for medium/small splits, and use cliff-safe hit-and-backpedal spacing so splits never corner you.

### Warden, Shulkers, and Guardians (exotic & endgame hazards)
- **Warden (strict stealth avoidance):** NEVER attack, shoot, sprint, or jump near a Warden. Immediately crouch/sneak (`sneak=true`, continuous across polls) and back away silently along safe walkable terrain until at least `>= 24` blocks clear.
- **Shulkers & Levitation:** Actively punch/break incoming `ShulkerBullet`s (`deflectProjectile` within `<= 5.2` blocks) and raise offhand shield while closing. If hit with Levitation while injured (`<= 14` HP), eat a golden apple proactively for Absorption/Regeneration fall protection, and finish the Shulker with bow (`>= 5.0` blocks) or full-charge melee.
- **Guardians & Elder Guardians:** Watch underwater `airSupply`—resurface before drowning (`airSupply < 110`), prefer bow shots from dry shore (`>= 4.5` blocks) when armed, and finish cleanly with full-charge strikes without stalling underwater behind a raised shield.

## Nether mobs and survival

- **Piglins:** Hostile unless wearing at least one piece of **gold armor** (helmet, chestplate, leggings, or boots). Even in gold armor, opening chests/barrels or mining gold near Piglins provokes them.
- **Piglin Brutes:** Always hostile regardless of gold armor, wield golden axes (5-second shield disable), and deal heavy melee damage—never shield-camp them.
- **Zombified Piglins:** Neutral unless provoked; attacking one angers the entire nearby pack.
- **Blazes & Ghasts:** Drink Fire Resistance before Blaze combat (`hunt_blazes`), raise shield against Blaze fireballs, and bow/melee cleanly. Against hovering Ghasts (up to 26 blocks), hold safe footing, deflect incoming fireballs (`deflectProjectile` aimed back at the Ghast within `<= 5.2` blocks), and counter-fire full-draw bow shots.
- **Hoglins, Wither Skeletons, Magma Cubes:** Hoglins deal heavy knockback—check cliff/lava direction masks before backpedaling (strafe laterally instead of backing off a ledge) and use bow at range (`>= 5.5` blocks) when armed. Wither Skeletons inflict **Wither** (flagged alongside Poison—drink `milk_bucket` immediately or eat food to out-heal) and are nearly 3 blocks tall (blocked by 2-block doorways). Magma Cubes are fire-immune and split like Slimes.

### Narrow Bridges, Lava Ledges, Loyalty Tridents, and Ender Pearl Escape
- **Narrow bridges & lava ledges:** On 3-wide Nether fortress bridges or cliffs over lava/drops, constrain all movement strictly to safe along-bridge compass directions (`safeDirMask` + 2-block `nearDropDirMask` clearance). Never strafe laterally off a narrow ledge, never jump or sprint while adjacent to a drop-off (`cliffDirMask != 0`), and engage crouch-sneak (`sneak=true`) near drop edges so Minecraft's edge-clamp prevents stepping into lava.
- **Loyalty Tridents in flight:** Throwing a **Loyalty** Trident temporarily removes it from inventory until it flies back (`tridentInFlight=true`). Stay calm on safe footing (never triggering unarmed retreat while your own Trident is returning), catch it before walking off, and never throw unenchanted Tridents or throw over lava or End void.
- **Ender Pearl emergency escape:** When trapped in lava or cornered with no safe walkout (`safeDirMask == 0`) while carrying `ender_pearl`, only throw when HP `> 6` (surviving 5-HP pearl landing damage) toward verified solid non-lava ground with line of sight—and never blind-pearl in the End.

### Multi-Bot Co-op Defense, Lingering Clouds, and Wither Boss Phases
- **Multi-bot co-op friendly-fire safety:** Other Wayfolk companions (`FolkPlayer`) are protected allies alongside players, Villagers, neutral Iron Golems, and tamed pets. Suppress sword sweep cleave when a teammate is adjacent, and refuse ranged bow/crossbow/trident shots when a teammate sits along, behind, or within melee clinch of the target (`bowBlockedByAlly`), flanking cleanly for safe melee or a clear sightline instead.
- **Harmful `AreaEffectCloud` puddles:** Immediately detect and step clear of lingering Dragon's Breath, Harming, Poison, or Wither clouds (`inHarmCloud`) using cliff/lava-safe movement (`cbEvadeCloud` / `ptEvadeCloud`) instead of standing inside lethal puddles during combat.
- **Wither Boss phase-switch tactics:** The Wither has two distinct combat phases. In **Phase 1** (`> 50%` HP, flying), engage with bow/crossbow from range (`>= 4.0` blocks) while shielding Wither skulls. Once **Wither Armor** activates at `<= 50%` HP (`projectileImmune=true`), the Wither is completely immune to arrows and tridents—stop shooting immediately (zero wasted arrows), switch to full-charge melee (`y+1.4` torso aim), clear Wither with `milk_bucket`, and maintain Healing/Golden Apple/Totem sustain.

### End Crystals, Ender Dragon Phases, and Multi-Bot Party Escort
- **End Crystals (safe ranged destruction only):** NEVER walk up to melee an `EndCrystal`—its explosion deals lethal blast damage at close range. Back off to `>= 8.0` blocks (`cbBackoffCrystal` / `ptBackoffCrystal`, steering clear of Dragon's Breath puddles and ledges), open line of sight around obsidian pillars, and snipe crystals cleanly with a Bow, Crossbow, or Loyalty Trident (`cbSnipeCrystal` / `ptSnipeCrystal`).
- **Ender Dragon phase-switch tactics:** Destroy healing End Crystals first from safe range. While the Ender Dragon is flying (`flying=true`), fire Bow/Crossbow shots (`>= 4.0` blocks) while stepping immediately clear of Dragon's Breath `AreaEffectCloud` puddles (`inHarmCloud`) and relying on water-bucket fall-save / Totem of Undying against wing knockback. When the Ender Dragon perches at the exit fountain (`isSitting()` -> `projectileImmune=true`), it deflects all arrows—stop shooting immediately (zero wasted arrows) and switch to full-charge melee strikes (`y+2.0` torso aim).
- **Multi-bot party escort coordination:** When two or more Wayfolk companions escort the same party leader (`join_party`), assign deterministic left/right shoulder formation slots (`partyCompanionRank`) with soft teammate separation so bots never crowd ledges, doorways, or each other's bow sightlines. During mixed ambushes, soft target de-duplication splits non-creeper hostiles while keeping Creeper-kite vectors clear of both the leader and teammates with zero friendly fire.

### Charged Creepers, Hard-Mode Door Breakers, and Boat-Crossing Ambushes
- **Charged Creepers (`charged=true`):** Lightning-struck Charged Creepers have **double blast power** (`6.0` vs `3.0`). Always add `+5` blocks to danger/safe kite distances (`13.5` danger / `16.5` safe) and only snipe with bow/crossbow from `>= 8.5` blocks so a Charged Creeper never detonates near chests, structures, or players.
- **Hard-difficulty wooden-door safety:** On **Hard** difficulty (`difficulty="hard"`), Zombies, Husks, Zombie Villagers, and Vindicators can break down wooden doors. Never passively hide behind a wooden door while a door-breaking mob attacks it—reposition/retreat into open space when unarmed or low HP, or engage cleanly when armed.
- **Boat & water-crossing ambushes:** If a Trident Drowned, Skeleton, or Creeper ambushes while sailing a wooden boat (`tkSailBoat`, `riding=true`), suspend boat travel and cleanly dismount (`cbDismount` / `ptDismount`) instead of sitting trapped as a boat passenger—shield/defeat the threat while watching `airSupply`, then resume by re-boarding the waiting boat or crossing onto shore.

## Mob-proofing & disaster recovery: death runs and creeper explosions

- **Base mob-proofing:** Enclose every building with solid walls, 3-block headroom, a closed wooden door in a clear 1×2 doorway (players/bots are 1×2), fence/glass windows (blocking 1×1 baby zombies and skeleton arrows), spider-proof roofs/overhangs, and `blockLight >= 1` lighting.
- **Creeper explosion spilled-loot emergency (5-minute despawn):** Dropped items from a blown-up chest or death despawn in **5 minutes (6,000 ticks)** once chunks are loaded. Both `recover_death` and `salvage_drops` outrank routine building/farming chores—immediately sweep spilled loot before despawn.
- **Corpse-camping death runs (`recover_death`):** If hostiles camp dropped gear while you are unarmed, **lure/kite them clear** of `deathPos` (especially creepers—never let a creeper detonate on dropped gear!), arc back around via A* `stepNav` to snatch your weapon & armor, re-equip immediately, and preserve `lastDeath` across combat interrupts until recovered.
- **Blown-up chest salvage (`salvage_drops`):**
  1. Immediately sweep all spilled valuables off the ground before despawn (interrupting routine chores once immediate swelling-creeper danger clears).
  2. Deposit rescued valuables into the nearest safe chest on the same floor level (`|Δy| <= 8`, avoiding inaccessible underground dungeon chests).
  3. **No surviving chest:** Craft a temporary crafting table (if needed) and a replacement chest from salvaged/carried logs or planks, place it safely, and store all rescued valuables inside.
  4. **Crater & wall-breach repair:** Reserve filler blocks (`dirt`, `cobblestone`, `*_planks`) and patch blast crater floors bottom-up, then patch 1–2 block blown-out exterior wall breaches while strictly preserving existing doorways.
