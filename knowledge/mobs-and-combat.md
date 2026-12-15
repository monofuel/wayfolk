# Hostile Mobs, Combat, and Night Survival

Reference tactics for Minecraft Java Edition 1.20.1.

## Day, night, and sleeping in beds

Always prefer sleeping at dusk or during thunderstorms in the Overworld to skip night mob spawns and reset insomnia.

- **When you can sleep:** In clear weather, beds work from time of day `12541` to `23458` (dusk through dawn). During a thunderstorm, beds work at any time of day.
- **Monster clearance:** A bed will refuse sleep if any hostile mob is within 8 blocks horizontally and 5 blocks vertically of the bed. Clear or lure nearby hostiles before sleeping.
- **Insomnia and Phantoms:** Going 3 in-game days (72,000 ticks) without sleeping or dying allows Phantoms to spawn at night in open sky. Sleeping in a bed resets the timer immediately.
- **Respawn point:** Clicking a bed in the Overworld sets your respawn point even during daytime. Keep the area around your bed well lit.
- **Never use beds in the Nether or End:** Attempting to sleep in the Nether or the End causes the bed to explode violently.

## Daytime hazards and lighting

Daylight does not guarantee safety around a base.

- **Creepers do not burn in sunlight:** Any creeper that spawned at night or wandered out of a cave stays hostile all day.
- **Spiders survive daylight:** Spiders become neutral in bright light unless already provoked or hit, and turn hostile again at night or in dark shade.
- **Undead can survive daytime:** Zombies, skeletons, strays, and drowned avoid burning while standing under trees/roofs, in water, or wearing a helmet. Husks never burn in sunlight.
- **Prevent spawns at base:** Hostile Overworld mobs spawn on opaque blocks at block light `0`. Keep town interiors, farms, walls, and staircase mines lit with torches or lanterns.

## Creepers and base protection

Creepers are the highest-risk threat to buildings and storage chests because their explosion destroys blocks.

- **Fuse and cancel distance:** A creeper starts a 1.5-second (30-tick) fuse when within roughly 3 blocks, hissing and swelling. Moving beyond roughly 7 blocks before detonation cancels the fuse.
- **Protect builds and chests:** Never melee a creeper next to houses, farms, enchanting rooms, or chests. Sprint away into open ground (more than 16 blocks to break aggro) so it cannot detonate near structures.
- **Safe fighting:** Prefer a bow from a distance in open ground. If melee is unavoidable in open ground, use hit-and-sprint-back spacing (one full-charge strike, immediately sprint > 7 blocks away until the fuse resets).
- **Emergency block:** A raised shield absorbs frontal creeper blast damage if cornered, though the terrain explosion still occurs. Cats and ocelots actively repel creepers.

## Ranged mobs, shields, and axes

Keep a shield in the offhand during combat and equip your best armor before engaging.

- **Skeletons, Strays, and Pillagers:** Hold the shield up to block frontal arrows and crossbow bolts while closing distance or trading bow shots. Wait for a full weapon attack charge (`>= 0.9`) before swinging melee.
- **Axe shield-disable:** Vindicators and Piglin Brutes wield axes that disable a raised shield for 5 seconds (100 ticks). Do not stand still blocking against axe mobs; kite, strike between swings, or use a bow.
- **Healing in combat:** Eat nutritious food whenever health or hunger drops so natural regeneration stays active. Retreat early if health drops low (`<= 8` HP) or when surrounded by 3 or more close hostiles.

## Endermen, Witches, and special Overworld mobs

- **Endermen:** Neutral unless stared at (crosshair on their head/eyes) or hit. Avoid looking directly at an Enderman's face. Endermen teleport away from arrows and projectiles, so never waste arrows on them. If provoked, fight in melee from under a 2-block-high roof (Endermen are 3 blocks tall) or while standing in water.
- **Witches:** High-priority targets that throw splash potions of poison, slowness, weakness, and harming while drinking healing/fire-resistance potions. Close in quickly with melee or heavy bow shots so they cannot out-heal damage; drink a milk bucket to clear poison.
- **Cave Spiders and Slimes:** Cave spiders inflict poison (clear with milk, keep spacing). Large and medium Slimes split into smaller slimes on death; avoid getting cornered while clearing splits.
- **Phantoms:** Prevent them by sleeping. If attacked outdoors at night, step under a solid roof or block/strike as they swoop down.

## Nether mobs and survival

- **Piglins:** Hostile unless you wear at least one piece of gold armor (helmet, chestplate, leggings, or boots). Even with gold armor, Piglins turn hostile if you open chests/barrels/shulker boxes or mine gold ore/blocks near them.
- **Zombified Piglins:** Neutral unless provoked. Hitting one angers all nearby Zombified Piglins as a pack—never swing at them unless already attacked.
- **Blazes and Ghasts:** Raise a shield to block Blaze fireballs and close in with melee or use a bow. Deflect Ghast fireballs by hitting them back or dodge behind cover and use a bow.
- **Hoglins, Wither Skeletons, and Magma Cubes:** Hoglins deal heavy knockback—stay away from cliffs and lava ledges. Wither Skeletons inflict Wither and are nearly 3 blocks tall (a 2-block doorway stops them). Magma Cubes split like Slimes and are immune to fire.

## Mob-proofing bases and explosion recovery

A safe base keeps hostile mobs from spawning inside or walking, shooting, or climbing in.

- **Enclosed rooms and doors:** Every house, workshop, and storage room needs solid walls, a solid roof, 3 blocks of interior headroom, and a closed wooden door in a clear 1×2 doorway (players and bots are 1 block wide × 2 blocks tall).
- **Baby zombies and skeletons:** Baby zombies fit through 1×1 openings and skeletons shoot arrows through open 1×1 windows. Fill window openings with fences or glass instead of leaving bare holes.
- **Spiders and perimeter walls:** Spiders are 2 blocks wide × 1 block tall and climb vertical walls. Keep roofs enclosed or add a 1-block outward overhang lip on perimeter walls.
- **Drowned in swamps and rivers:** Drowned (especially with tridents) attack from water even in daytime. Keep shorelines well lit and raise a shield against thrown tridents.
- **Creeper explosion spilled-loot emergency:** Dropped items from a blown-up chest or death despawn in **5 minutes (6,000 ticks)** once chunks are loaded. Immediately sweep up spilled items (`salvage_drops`) and store them in a surviving or newly placed chest before repairing craters or walls. Prioritize `recover_death` immediately after respawning.
