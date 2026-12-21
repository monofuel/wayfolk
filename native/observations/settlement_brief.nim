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

proc hasBuiltKeyword(landmarks: JsonNode, keywords: openArray[string]): bool =
  if landmarks == nil or landmarks.kind != JArray:
    return false
  for lm in landmarks:
    if lm.kind != JObject: continue
    let k = lm{"kind"}.getStr().toLowerAscii()
    for kw in keywords:
      if kw in k:
        return true
  false

proc hasDiscoveryKind(discoveries: JsonNode, kind: string): bool =
  if discoveries == nil or discoveries.kind != JArray:
    return false
  for d in discoveries:
    if d.kind == JObject and d{"kind"}.getStr().toLowerAscii() == kind:
      return true
  false

proc formatCreativeInspiration*(totals: Table[string, int], discoveries, landmarks: JsonNode): string =
  ## Suggest 2-3 compact, achievable architectural ideas matched to terrain, stock, and unbuilt gaps.
  if totals.len == 0:
    return ""
  var woodCount, stoneCount, copperCount, lightCount, glassCount = 0
  for item, count in totals:
    if count <= 0: continue
    if item.endsWith("_planks") or item.endsWith("_log") or item.endsWith("_stairs") or item.endsWith("_slab") or item.endsWith("_fence"):
      woodCount += count
    if item in ["cobblestone", "cobbled_deepslate", "stone", "stone_bricks", "deepslate_bricks", "bricks", "sandstone"] or item.endsWith("_bricks"):
      stoneCount += count
    if "copper" in item:
      copperCount += count
    if item in ["lantern", "soul_lantern", "campfire", "soul_campfire", "torch", "soul_torch", "glowstone", "sea_lantern"]:
      lightCount += count
    if "glass" in item:
      glassCount += count

  if woodCount + stoneCount + copperCount < 8:
    return ""

  var ideas: seq[string]
  proc addIdea(text: string) =
    if ideas.len < 3 and text notin ideas:
      ideas.add text

  if hasDiscoveryKind(discoveries, "waterfront"):
    if not hasBuiltKeyword(landmarks, ["pier", "dock"]) and woodCount >= 8:
      addIdea("timber pier/dock")
    elif not hasBuiltKeyword(landmarks, ["bridge"]) and woodCount + stoneCount >= 10:
      addIdea("arched footbridge")
  if hasDiscoveryKind(discoveries, "overlook") and not hasBuiltKeyword(landmarks, ["balcony", "lookout", "beacon"]) and stoneCount + woodCount >= 10:
    addIdea("lookout balcony/battlement")
  if hasDiscoveryKind(discoveries, "grove") and not hasBuiltKeyword(landmarks, ["gazebo", "pavilion"]) and woodCount >= 8:
    addIdea("lantern woodland gazebo")
  if hasDiscoveryKind(discoveries, "cave_mouth") and not hasBuiltKeyword(landmarks, ["arch", "gate"]) and stoneCount >= 10:
    addIdea("lit stone cave archway")
  if copperCount >= 4 and not hasBuiltKeyword(landmarks, ["shrine", "pavilion"]):
    addIdea("copper-trimmed shrine")
  if glassCount >= 4 and stoneCount + woodCount >= 12 and not hasBuiltKeyword(landmarks, ["greenhouse", "conservatory", "observatory"]):
    addIdea("glass conservatory")
  if lightCount >= 2 and woodCount + stoneCount >= 10 and not hasBuiltKeyword(landmarks, ["garden", "courtyard", "plaza"]):
    addIdea("campfire garden with plaque")
  if ideas.len < 2 and woodCount >= 12 and not hasBuiltKeyword(landmarks, ["bridge"]):
    addIdea("footbridge")
  if ideas.len < 2 and stoneCount >= 16 and not hasBuiltKeyword(landmarks, ["lookout", "tower", "balcony"]):
    addIdea("stone lookout balcony")
  if ideas.len < 2 and woodCount + stoneCount >= 12 and not hasBuiltKeyword(landmarks, ["gazebo"]):
    addIdea("lantern gazebo")

  if ideas.len == 0:
    return ""
  "Fresh ideas for open plots: " & ideas.join(", ") & "."

proc formatSettlementBrief*(carried: seq[InvItem], stock: Table[string, int],
    landmarks: JsonNode, discoveries: JsonNode = nil): string =
  ## Build a concise summary of ready architectural blocks, existing builds, and terrain-matched ideas.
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

  let ideas = formatCreativeInspiration(totals, discoveries, landmarks)
  if ideas.len > 0:
    parts.add ideas

  parts.join(" ")

proc formatCreativePitch*(carried: seq[InvItem], stock: Table[string, int],
    landmarks, discoveries: JsonNode): string =
  ## Compose a crisp, instant VR pitch of 2-3 biome/stock-matched build ideas referencing nearby landmarks.
  var totals = initTable[string, int]()
  for stack in carried:
    if stack.count > 0 and isArchitecturalBlock(stack.item):
      totals[stack.item] = totals.getOrDefault(stack.item) + stack.count
  for item, count in stock:
    if count > 0 and isArchitecturalBlock(item):
      totals[item] = totals.getOrDefault(item) + count

  var spotRefs: seq[string]
  if discoveries != nil and discoveries.kind == JArray:
    for i in countdown(discoveries.len - 1, 0):
      let d = discoveries[i]
      if d.kind != JObject: continue
      let lbl = d{"label"}.getStr("").strip()
      if lbl.len > 0 and lbl notin spotRefs:
        spotRefs.add lbl
        if spotRefs.len >= 2: break
  if spotRefs.len < 2 and landmarks != nil and landmarks.kind == JArray:
    for i in countdown(landmarks.len - 1, 0):
      let lm = landmarks[i]
      if lm.kind != JObject: continue
      var k = lm{"kind"}.getStr("").strip().toLowerAscii()
      if k.startsWith("ascii:"): k = k[6 .. ^1]
      k = k.replace('_', ' ').strip()
      if k.len > 0 and k notin spotRefs:
        spotRefs.add k
        if spotRefs.len >= 2: break

  let rawIdeas = formatCreativeInspiration(totals, discoveries, landmarks)
  let cleanIdeas =
    if rawIdeas.startsWith("Fresh ideas for open plots: "):
      rawIdeas["Fresh ideas for open plots: ".len .. ^1].strip(chars = {'.', ' '})
    else:
      ""

  let spotClause =
    if spotRefs.len == 2: &" near our {spotRefs[0]} or {spotRefs[1]}"
    elif spotRefs.len == 1: &" near our {spotRefs[0]}"
    else: ""

  if cleanIdeas.len > 0:
    return &"With what we've got in stock{spotClause}, we could build a {cleanIdeas} — pick one and I'll get started!"
  &"Let's grab a quick batch of planks and stone — we could put up a cozy lookout balcony, footbridge, or lantern gazebo{spotClause}!"
