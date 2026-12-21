## High-signal architectural material palette and existing settlement build summary (#128).
## Keeps LLM context compact while letting Qwen4 and OpenRouter see real buildable blocks
## (stairs, fences, slabs, glass, copper, bricks, planks, lighting, doors) and prior builds.

import
  std/[algorithm, json, strformat, strutils, tables],
  ../bot/types

const
  MaxPaletteItems = 14
  MaxLandmarkItems = 8

proc isArchitecturalBlock*(name: string): bool =
  ## True for survival building, trim, roof, lighting, and decorative block IDs.
  if name.len == 0: return false
  if name in ["cobblestone", "cobbled_deepslate", "stone", "smooth_stone", "deepslate",
      "stone_bricks", "mossy_stone_bricks", "cracked_stone_bricks", "chiseled_stone_bricks",
      "deepslate_bricks", "deepslate_tiles", "polished_deepslate", "polished_andesite",
      "polished_diorite", "polished_granite", "bricks", "mud_bricks", "nether_bricks",
      "quartz_block", "sandstone", "smooth_sandstone", "cut_sandstone",
      "copper_block", "cut_copper", "exposed_copper", "weathered_copper", "oxidized_copper",
      "amethyst_block", "glass", "glass_pane", "tinted_glass", "glowstone", "sea_lantern",
      "lantern", "soul_lantern", "torch", "soul_torch", "campfire", "soul_campfire",
      "bookshelf", "hay_block", "moss_block", "flower_pot", "ladder", "chain", "iron_bars",
      "scaffolding", "barrel", "crafting_table", "furnace"]:
    return true
  for suffix in ["_planks", "_log", "_wood", "_stairs", "_slab", "_fence", "_fence_gate",
      "_wall", "_door", "_trapdoor", "_wool", "_terracotta", "_concrete",
      "_stained_glass", "_stained_glass_pane", "_bricks", "_sign"]:
    if name.endsWith(suffix):
      return true
  false

proc formatSettlementBrief*(carried: seq[InvItem], stock: Table[string, int],
    landmarks: JsonNode): string =
  ## Build a concise 1-2 sentence summary of ready architectural blocks and existing builds.
  var totals = initTable[string, int]()
  for stack in carried:
    if stack.count > 0 and isArchitecturalBlock(stack.item):
      totals[stack.item] = totals.getOrDefault(stack.item) + stack.count
  for item, count in stock:
    if count > 0 and isArchitecturalBlock(item):
      totals[item] = totals.getOrDefault(item) + count

  var ranked: seq[tuple[item: string, count: int]]
  for item, count in totals:
    ranked.add (item, count)
  ranked.sort(proc(a, b: tuple[item: string, count: int]): int =
    result = cmp(b.count, a.count)
    if result == 0: result = cmp(a.item, b.item))

  var parts: seq[string]
  if ranked.len > 0:
    var items: seq[string]
    for i in 0 ..< min(ranked.len, MaxPaletteItems):
      items.add &"{ranked[i].item}={ranked[i].count}"
    parts.add "Build palette ready: " & items.join(", ") & "."

  if landmarks != nil and landmarks.kind == JArray and landmarks.len > 0:
    var built: seq[string]
    let startIdx = max(0, landmarks.len - MaxLandmarkItems)
    for i in startIdx ..< landmarks.len:
      let lm = landmarks[i]
      if lm.kind != JObject: continue
      let label = lm{"kind"}.getStr().strip()
      if label.len == 0: continue
      if lm.hasKey("x") and lm.hasKey("y") and lm.hasKey("z"):
        let
          lx = lm{"x"}.getInt
          ly = lm{"y"}.getInt
          lz = lm{"z"}.getInt
        built.add &"{label}@({lx},{ly},{lz})"
      else:
        built.add label
    if built.len > 0:
      parts.add "Existing settlement builds (do not duplicate or collide): " & built.join(", ") & "."

  parts.join(" ")
