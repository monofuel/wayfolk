## Map Minecraft item IDs to the ore families reported by the world adapters.

import std/strutils

type MiningMeasure* = enum
  minedItems = "items"
  minedBlocks = "blocks"

const MiningKinds* = [
  ("raw_iron", "iron"), ("iron_ore", "iron"), ("deepslate_iron_ore", "iron"),
  ("raw_copper", "copper"), ("copper_ore", "copper"), ("deepslate_copper_ore", "copper"),
  ("raw_gold", "gold"), ("gold_ore", "gold"), ("deepslate_gold_ore", "gold"),
  ("nether_gold_ore", "gold"), ("gold_nugget", "gold"),
  ("coal", "coal"), ("coal_ore", "coal"), ("deepslate_coal_ore", "coal"),
  ("diamond", "diamond"), ("diamond_ore", "diamond"), ("deepslate_diamond_ore", "diamond"),
  ("emerald", "emerald"), ("emerald_ore", "emerald"), ("deepslate_emerald_ore", "emerald"),
  ("lapis_lazuli", "lapis"), ("lapis_ore", "lapis"), ("deepslate_lapis_ore", "lapis"),
  ("redstone", "redstone"), ("redstone_ore", "redstone"), ("deepslate_redstone_ore", "redstone"),
  ("quartz", "quartz"), ("nether_quartz_ore", "quartz"),
  ("ancient_debris", "netherite_scrap"), ("netherite_scrap", "netherite_scrap"), ("obsidian", "obsidian")]

proc miningFamily*(item: string): string =
  ## Omit items with no known extraction family.
  for (name, family) in MiningKinds:
    if item == name: return family

proc miningMeasure*(item: string): MiningMeasure =
  ## Requests for an ore block count cuts. Requests for its drop count collected items.
  if item.endsWith("_ore") or item == "ancient_debris": minedBlocks else: minedItems

proc miningBlockName*(name: string): bool =
  ## Identify vanilla ore and the other separately recognized mineral blocks.
  name in ["ancient_debris", "obsidian"] or name.endsWith("_ore")

proc resourcePatterns*(item: string): seq[string] =
  ## Use the observed block family when searching for a requested ingredient.
  case item
  of "cobblestone": @["stone"]
  of "obsidian", "ancient_debris": @[item]
  else:
    let family = miningFamily(item)
    @["*" & (if family.len == 0: item else: family) & "_ore"]
