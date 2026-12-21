## Shared recognition of player-made materials.

import
  std/strutils

const
  SurfaceFill* = ["dirt", "cobblestone", "stone_bricks"]
  TrackFill* = ["cobblestone", "stone_bricks", "dirt"]

  Paving* = ["dirt_path", "gravel", "cobblestone", "mossy_cobblestone", "stone_bricks",
    "cracked_stone_bricks", "mossy_stone_bricks", "polished_andesite", "polished_granite", "cobbled_deepslate",
    "deepslate_bricks", "bricks", "mud_bricks", "packed_mud", "smooth_stone", "sandstone"]
  PavingSuffixes* = ["_slab", "_stairs", "_planks"]

proc roadTile*(name: string): bool =
  ## Visible paving shared by the builder and the on-foot route check.
  for suffix in PavingSuffixes:
    if name.endsWith(suffix): return true
  name in Paving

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
  name in ["cobblestone", "cobbled_deepslate", "deepslate_bricks", "mossy_cobblestone", "stone_bricks", "bricks", "glass", "glass_pane",
    "crafting_table", "chest", "trapped_chest", "barrel", "furnace", "blast_furnace", "smoker",
    "torch", "wall_torch", "lantern", "soul_lantern", "bookshelf", "ladder", "campfire",
    "anvil", "enchanting_table", "brewing_stand", "iron_bars"]

proc isSalvageValuable*(item: string): bool =
  ## True when a loose dropped item on the ground is valuable gear, ore, storage, or station loot
  ## that must be rescued immediately (e.g. after a creeper destroys a chest) before 5-minute despawn.
  item in ["diamond", "diamond_block", "emerald", "emerald_block", "netherite_ingot", "netherite_scrap",
    "netherite_block", "ancient_debris", "iron_ingot", "iron_block", "raw_iron", "gold_ingot",
    "gold_block", "raw_gold", "copper_ingot", "lapis_lazuli", "redstone", "coal", "charcoal",
    "chest", "trapped_chest", "barrel", "ender_chest", "crafting_table", "furnace", "blast_furnace",
    "smoker", "enchanting_table", "anvil", "smithing_table", "brewing_stand", "beacon",
    "enchanted_book", "totem_of_undying", "elytra", "ender_pearl", "ender_eye", "blaze_rod",
    "golden_apple", "enchanted_golden_apple", "saddle", "name_tag", "bucket", "water_bucket",
    "lava_bucket", "flint_and_steel", "shield", "bow", "crossbow", "trident", "fishing_rod", "shears"] or
    item.endsWith("_pickaxe") or item.endsWith("_axe") or item.endsWith("_shovel") or
    item.endsWith("_sword") or item.endsWith("_hoe") or item.endsWith("_helmet") or
    item.endsWith("_chestplate") or item.endsWith("_leggings") or item.endsWith("_boots") or
    item.endsWith("_shulker_box") or item.endsWith("shulker_box")

proc pickaxeTier*(item: string): int =
  ## Vanilla harvest tier for pickaxes (-1=not a pickaxe, 0=wood/gold, 1=stone, 2=iron, 3=diamond, 4=netherite).
  case item
  of "netherite_pickaxe": 4
  of "diamond_pickaxe": 3
  of "iron_pickaxe": 2
  of "stone_pickaxe": 1
  of "wooden_pickaxe", "golden_pickaxe": 0
  else: -1
