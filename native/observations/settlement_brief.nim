## High-signal architectural material palette and existing settlement build summary (#128).
## Keeps LLM context compact while letting Qwen4 and OpenRouter see real buildable blocks
## (stairs, fences, slabs, glass, copper, bricks, planks, lighting, doors) and prior builds.

import
  std/[algorithm, json, options, strformat, strutils, tables],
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
  ## Match existing built themes against both landmark `kind` and sanitized `name` so the bot never repeats a theme.
  if landmarks == nil or landmarks.kind != JArray:
    return false
  for lm in landmarks:
    if lm.kind != JObject: continue
    let
      k = lm{"kind"}.getStr().toLowerAscii()
      n = lm{"name"}.getStr().toLowerAscii()
    for kw in keywords:
      if kw in k or kw in n:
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
    if not hasBuiltKeyword(landmarks, ["pier", "dock", "jetty", "wharf"]) and woodCount >= 8:
      addIdea("timber pier/dock")
    elif not hasBuiltKeyword(landmarks, ["bridge", "crossing", "footbridge"]) and woodCount + stoneCount >= 10:
      addIdea("arched footbridge")
  if hasDiscoveryKind(discoveries, "overlook") and not hasBuiltKeyword(landmarks, ["balcony", "lookout", "beacon"]) and stoneCount + woodCount >= 10:
    addIdea("lookout balcony/battlement")
  if hasDiscoveryKind(discoveries, "grove") and not hasBuiltKeyword(landmarks, ["gazebo", "pavilion", "arbor"]) and woodCount >= 8:
    addIdea("lantern woodland gazebo")
  if hasDiscoveryKind(discoveries, "cave_mouth") and not hasBuiltKeyword(landmarks, ["arch", "gate", "portal"]) and stoneCount >= 10:
    addIdea("lit stone cave archway")
  if copperCount >= 4 and not hasBuiltKeyword(landmarks, ["shrine", "pavilion", "monument", "fountain"]):
    addIdea("copper-trimmed shrine")
  if glassCount >= 4 and stoneCount + woodCount >= 12 and not hasBuiltKeyword(landmarks, ["observatory", "greenhouse", "conservatory", "starlight"]):
    addIdea("glass observatory")
  if lightCount >= 2 and woodCount + stoneCount >= 10 and not hasBuiltKeyword(landmarks, ["campfire", "lounge", "garden", "courtyard", "plaza"]):
    addIdea("campfire lounge with plaque")
  if woodCount >= 10 and not hasBuiltKeyword(landmarks, ["market", "stall", "bazaar", "shop", "trade"]):
    addIdea("covered market stall")
  if woodCount + stoneCount >= 12 and not hasBuiltKeyword(landmarks, ["library", "nook", "study", "reading", "book"]):
    addIdea("cozy library nook")
  if ideas.len < 3 and woodCount >= 12 and not hasBuiltKeyword(landmarks, ["bridge", "footbridge"]):
    addIdea("arched footbridge")
  if ideas.len < 3 and stoneCount >= 16 and not hasBuiltKeyword(landmarks, ["lookout", "tower", "balcony", "watchtower"]):
    addIdea("watchtower balcony")
  if ideas.len < 3 and woodCount + stoneCount >= 12 and not hasBuiltKeyword(landmarks, ["gazebo", "pavilion"]):
    addIdea("lantern gazebo")
  if ideas.len < 3 and stoneCount + woodCount >= 10 and not hasBuiltKeyword(landmarks, ["well", "fountain", "clock", "bell"]):
    addIdea("stone courtyard well")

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

proc sanitizeCreativeTheme*(raw: string): string =
  ## Keep a compact, safe alphanumeric+space description of a player's creative build theme.
  for ch in raw.strip().toLowerAscii():
    if ch in {'a'..'z', '0'..'9', ' ', '-'}:
      result.add ch
  result = result.splitWhitespace().join(" ").strip()
  if result.len > 48:
    result = result[0 ..< 48].strip()

proc isLocalFlatSupport(name: string): bool =
  name in ["grass_block", "dirt", "coarse_dirt", "podzol", "rooted_dirt", "stone",
    "sand", "red_sand", "gravel", "snow_block", "moss_block", "mud", "clay", "sandstone"]

proc isLocalClearSpace(name: string): bool =
  name in ["air", "cave_air", "grass", "tall_grass", "snow", "fern", "large_fern",
    "dandelion", "poppy", "azure_bluet", "oxeye_daisy", "cornflower", "lily_of_the_valley"]

proc findLocalClearPlot*(anchor: BlockPos, blockAt: proc(pos: BlockPos): string): Option[tuple[x, y, z, side: int]] =
  ## Scan the bot's already-observed 9x5x9 neighborhood around `anchor` for a flat, dry 5x5 or 3x3 build plot.
  for side in [5, 3]:
    var
      found = false
      bestDist = high(int)
      bestPlot: tuple[x, y, z, side: int]
    let half = side div 2
    for dy in -1 .. 0:
      let floorY = anchor.y + dy
      for ox in -4 .. (4 - side + 1):
        for oz in -4 .. (4 - side + 1):
          var ok = true
          block checkPlot:
            for dx in 0 ..< side:
              for dz in 0 ..< side:
                let
                  wx = anchor.x + ox + dx
                  wz = anchor.z + oz + dz
                if not isLocalFlatSupport(blockAt((wx, floorY - 1, wz))):
                  ok = false
                  break checkPlot
                for hy in 0 .. 2:
                  if floorY + hy <= anchor.y + 2:
                    if not isLocalClearSpace(blockAt((wx, floorY + hy, wz))):
                      ok = false
                      break checkPlot
          if ok:
            let
              px = anchor.x + ox
              pz = anchor.z + oz
              d = abs(px + half - anchor.x) + abs(pz + half - anchor.z) + 2 * abs(dy)
            if not found or d < bestDist:
              found = true
              bestDist = d
              bestPlot = (px, floorY, pz, side)
    if found:
      return some(bestPlot)
  none(tuple[x, y, z, side: int])

proc formatCoopCreativeBuildBrief*(theme: string, anchor: BlockPos, carried: seq[InvItem],
    stock: Table[string, int], landmarks, discoveries: JsonNode,
    clearPlot: Option[tuple[x, y, z, side: int]]): string =
  ## Enrich VR chat context when a player asks for an original build theme beside them
  ## without interfering with standard blueprint, remodel, or repair workflows.
  let cleanTheme = sanitizeCreativeTheme(theme)
  if cleanTheme.len == 0:
    return ""
  var parts: seq[string]
  parts.add &"Co-op creative build request (\"{cleanTheme}\") near ({anchor.x},{anchor.y},{anchor.z}):"
  if clearPlot.isSome:
    let p = clearPlot.get()
    parts.add &"Nearby clear plot ready at ({p.x},{p.y},{p.z}) ({p.side}x{p.side} flat ground)."
  else:
    parts.add &"Survey nearby with inspect_block_map (radius 5, vertical 3) around ({anchor.x},{anchor.y},{anchor.z}) or omit x/y/z for automatic clear-plot selection."
  let brief = formatSettlementBrief(carried, stock, landmarks, discoveries)
  if brief.len > 0:
    parts.add brief
  parts.add "Use build_design with a descriptive name matching the theme, materials from available stock, usable access and lighting — completion is recorded automatically in our journal."
  parts.join(" ")
