## Shared recognition of player-made materials.

import
  std/strutils

proc isBuildingBlock*(name: string): bool =
  ## Detect player-placed structural blocks so forestry, mining, and site selection protect player builds.
  if name == "" or name in ["air", "cave_air", "void_air", "snow", "grass", "tall_grass", "fern", "large_fern"]:
    return false
  if name.endsWith("_planks") or name.endsWith("_stairs") or name.endsWith("_slab") or
     name.endsWith("_door") or name.endsWith("_trapdoor") or name.endsWith("_fence") or
     name.endsWith("_fence_gate") or name.endsWith("_wall") or name.endsWith("_glass") or
     name.endsWith("_glass_pane") or name.endsWith("_bed") or name.endsWith("_sign") or
     name.endsWith("_wall_sign") or name.endsWith("_wool") or name.endsWith("_carpet") or
     name.startsWith("stripped_"):
    return true
  name in ["cobblestone", "mossy_cobblestone", "stone_bricks", "bricks", "glass", "glass_pane",
    "crafting_table", "chest", "trapped_chest", "barrel", "furnace", "blast_furnace", "smoker",
    "torch", "wall_torch", "lantern", "soul_lantern", "bookshelf", "ladder", "campfire",
    "anvil", "enchanting_table", "brewing_stand", "iron_bars"]
