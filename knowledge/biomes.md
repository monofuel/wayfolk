# Biomes

## Game mechanics (Java Edition 1.20.1)

A biome is an area within a dimension, not a dimension itself. Biomes affect
climate, what terrain and vegetation generate, and which mobs can spawn. A
biome tells you what to look for, not what is present at your location.[1]

| Example Overworld biome | What to look for |
| --- | --- |
| Plains | Open grassland with occasional oak trees. Horses, donkeys, and common farm animals can spawn here.[2][6] |
| Forest | Dense oak and birch trees. Useful for either kind of wood, but check the log type before cutting.[3][6] |
| Desert | Sand, sandstone, and cacti; no rain. Husks can spawn here.[4][6] |
| Mangrove swamp | Mangrove trees, mud, and water. Roots and water can make a straight-looking route hard to walk.[5][6] |

## Use this when exploring

Pick a biome that fits the goal, but use observed landmarks and reachable
terrain to choose the route. For mangrove logs, look for a mangrove swamp
rather than assuming any swamp will do. Confirm the tree species, check how
to get back across the wet ground, and count the logs you actually collect.
If you haven't found the biome or the resource, say what you've searched;
don't report it as present, absent everywhere, or unreachable.

## Registered biomes in Java Edition 1.20.1

Vanilla has **64 registered biomes**: 53 Overworld, 5 Nether, 5 End, and the
special `the_void` entry. The IDs below omit the `minecraft:` prefix. The
Overworld subgroups are for browsing, not extra registry categories.[7][8]

### Overworld (53)

- **Plains and wetlands:** `plains`, `sunflower_plains`, `meadow`, `swamp`,
  `mangrove_swamp`, `mushroom_fields`.
- **Forests, taigas, and jungles:** `forest`, `birch_forest`,
  `old_growth_birch_forest`, `dark_forest`, `flower_forest`, `cherry_grove`,
  `taiga`, `snowy_taiga`, `old_growth_pine_taiga`, `old_growth_spruce_taiga`,
  `jungle`, `sparse_jungle`, `bamboo_jungle`.
- **Dry regions:** `desert`, `savanna`, `savanna_plateau`, `windswept_savanna`,
  `badlands`, `wooded_badlands`, `eroded_badlands`.
- **Snow and high ground:** `snowy_plains`, `ice_spikes`, `grove`,
  `snowy_slopes`, `frozen_peaks`, `jagged_peaks`, `stony_peaks`,
  `windswept_hills`, `windswept_gravelly_hills`, `windswept_forest`.
- **Coasts and rivers:** `beach`, `snowy_beach`, `stony_shore`, `river`,
  `frozen_river`.
- **Oceans:** `ocean`, `deep_ocean`, `warm_ocean`, `lukewarm_ocean`,
  `deep_lukewarm_ocean`, `cold_ocean`, `deep_cold_ocean`, `frozen_ocean`,
  `deep_frozen_ocean`.
- **Underground:** `dripstone_caves`, `lush_caves`, `deep_dark`.

### Nether (5)

`nether_wastes`, `soul_sand_valley`, `crimson_forest`, `warped_forest`,
`basalt_deltas`.

### End (5)

`the_end`, `end_highlands`, `end_midlands`, `end_barrens`, `small_end_islands`.

### Special (1)

`the_void`.

## Sources

[1] https://minecraft.wiki/w/Biome — Minecraft Wiki — Biome
[2] https://minecraft.wiki/w/Plains — Minecraft Wiki — Plains
[3] https://minecraft.wiki/w/Forest — Minecraft Wiki — Forest
[4] https://minecraft.wiki/w/Desert — Minecraft Wiki — Desert
[5] https://minecraft.wiki/w/Mangrove_Swamp — Minecraft Wiki — Mangrove Swamp
[6] https://github.com/misode/mcmeta/tree/1.20.1-data-json/data/minecraft/worldgen/biome — mcmeta — Java 1.20.1 vanilla biome data
[7] https://raw.githubusercontent.com/misode/mcmeta/1.20.1-summary/registries/data.json — mcmeta — Java 1.20.1 registries
[8] https://github.com/misode/mcmeta/tree/1.20.1-data/data/minecraft/tags/worldgen/biome — mcmeta — Java 1.20.1 biome tags
