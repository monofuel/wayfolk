## High-signal architectural material palette and existing settlement build summary (#128).
## Keeps LLM context compact while letting Qwen4 and OpenRouter see real buildable blocks
## (stairs, fences, slabs, glass, copper, bricks, planks, lighting, doors) and prior builds.

import
  std/[algorithm, json, options, strformat, strutils, tables],
  ../bot/[build_plots, types]

const
  MaxPaletteItems = 14
  MaxLandmarkItems = 8
  CreativeDesignTwists = [
    "arched silhouette with layered trim",
    "sunken lantern court with corner posts",
    "stepped lookout balcony with railing",
    "waterfront deck with hanging lanterns",
    "twin banner posts flanking the entrance",
    "pitched roof with recessed glazed windows"
  ]

proc isArchitecturalBlock*(name: string): bool =
  ## True for survival building, trim, roof, lighting, and VR decorative block IDs.
  if name.len == 0: return false
  if name in ["cobblestone", "cobbled_deepslate", "stone", "smooth_stone", "deepslate",
      "stone_bricks", "mossy_stone_bricks", "cracked_stone_bricks", "chiseled_stone_bricks",
      "deepslate_bricks", "deepslate_tiles", "polished_deepslate", "polished_andesite",
      "polished_diorite", "polished_granite", "bricks", "mud_bricks", "nether_bricks",
      "quartz_block", "sandstone", "smooth_sandstone", "cut_sandstone",
      "copper_block", "cut_copper", "exposed_copper", "weathered_copper", "oxidized_copper",
      "amethyst_block", "glass", "glass_pane", "tinted_glass", "glowstone", "sea_lantern",
      "lantern", "soul_lantern", "torch", "soul_torch", "campfire", "soul_campfire",
      "bookshelf", "hay_block", "moss_block", "moss_carpet", "flower_pot", "ladder", "chain",
      "iron_bars", "scaffolding", "barrel", "crafting_table", "furnace",
      "rail", "powered_rail", "detector_rail", "activator_rail",
      "item_frame", "glow_item_frame", "painting", "bell", "vine", "glow_lichen",
      "azalea", "flowering_azalea", "azalea_leaves", "flowering_azalea_leaves",
      "dandelion", "poppy", "blue_orchid", "allium", "azure_bluet", "oxeye_daisy",
      "cornflower", "lily_of_the_valley", "sunflower", "lilac", "rose_bush", "peony",
      "pink_petals", "spore_blossom", "torchflower", "pitcher_plant",
      "banner", "carpet", "flower", "sign"]:
    return true
  for suffix in ["_planks", "_log", "_wood", "_stairs", "_slab", "_fence", "_fence_gate",
      "_wall", "_door", "_trapdoor", "_wool", "_terracotta", "_concrete",
      "_stained_glass", "_stained_glass_pane", "_bricks", "_sign", "_hanging_sign",
      "_banner", "_carpet", "_tulip", "_rail", "_azalea", "_moss"]:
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

proc pickDesignTwist*(landmarks, discoveries: JsonNode): string =
  ## Rotate a compact 1-line architectural silhouette twist as the settlement grows.
  let
    lmCount = if landmarks != nil and landmarks.kind == JArray: landmarks.len else: 0
    discCount = if discoveries != nil and discoveries.kind == JArray: discoveries.len else: 0
  CreativeDesignTwists[(lmCount + discCount) mod CreativeDesignTwists.len]

proc formatCreativeInspiration*(totals: Table[string, int], discoveries, landmarks: JsonNode): string =
  ## Suggest 2-3 compact, achievable architectural or decorative ideas matched to terrain, stock, and unbuilt gaps.
  if totals.len == 0:
    return ""
  var
    woodCount, stoneCount, copperCount, lightCount, glassCount = 0
    campfireCount, floraCount, signageCount, railCarpetCount, positiveCount = 0
  for item, count in totals:
    if count <= 0: continue
    positiveCount += count
    if item.endsWith("_planks") or item.endsWith("_log") or item.endsWith("_stairs") or item.endsWith("_slab") or item.endsWith("_fence"):
      woodCount += count
    if item in ["cobblestone", "cobbled_deepslate", "stone", "stone_bricks", "deepslate_bricks", "bricks", "sandstone"] or item.endsWith("_bricks"):
      stoneCount += count
    if "copper" in item:
      copperCount += count
    if item in ["lantern", "soul_lantern", "campfire", "soul_campfire", "torch", "soul_torch", "glowstone", "sea_lantern", "chain"]:
      lightCount += count
    if item in ["campfire", "soul_campfire"]:
      campfireCount += count
    if "glass" in item:
      glassCount += count
    if item in ["flower_pot", "flower", "dandelion", "poppy", "blue_orchid", "allium", "azure_bluet",
        "oxeye_daisy", "cornflower", "lily_of_the_valley", "sunflower", "lilac", "rose_bush", "peony",
        "pink_petals", "spore_blossom", "torchflower", "pitcher_plant", "vine", "glow_lichen",
        "azalea", "flowering_azalea", "azalea_leaves", "flowering_azalea_leaves", "moss_block", "moss_carpet"] or
        item.endsWith("_tulip") or item.endsWith("_azalea") or item.endsWith("_moss"):
      floraCount += count
    if item in ["banner", "sign", "painting", "item_frame", "glow_item_frame", "bell"] or
        item.endsWith("_banner") or item.endsWith("_sign") or item.endsWith("_hanging_sign"):
      signageCount += count
    if item in ["carpet", "rail", "powered_rail", "detector_rail", "activator_rail"] or
        item.endsWith("_carpet") or item.endsWith("_rail"):
      railCarpetCount += count

  if positiveCount == 0:
    return ""

  var ideas: seq[string]
  proc addIdea(text: string) =
    if ideas.len < 3 and text notin ideas:
      ideas.add text

  let twist = pickDesignTwist(landmarks, discoveries)
  if woodCount + stoneCount + copperCount < 8:
    if campfireCount > 0:
      addIdea("cozy campfire nook")
    if lightCount > 0:
      addIdea("lantern path accent")
    if floraCount > 0:
      addIdea("flower-pot garden border")
    if signageCount > 0:
      addIdea("banner trail plaque")
    if railCarpetCount > 0:
      addIdea("carpeted garden bench")
    if ideas.len == 0:
      addIdea("small decorative trail marker")
    return "Fresh ideas for open plots: " & ideas.join(", ") & ". Design twist: " & twist & "."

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
  "Fresh ideas for open plots: " & ideas.join(", ") & ". Design twist: " & twist & "."

proc formatSettlementBrief*(carried: seq[InvItem], stock: Table[string, int],
    landmarks: JsonNode, discoveries: JsonNode = nil,
    clearPlots: seq[tuple[x, y, z, side: int]] = @[]): string =
  ## Build a concise summary of ready architectural blocks, existing builds, clear plots, and terrain-matched ideas.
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

  if clearPlots.len > 0:
    var plotRefs: seq[string]
    for p in clearPlots:
      plotRefs.add &"({p.x},{p.y},{p.z})[{p.side}x{p.side}]"
    parts.add "Surveyed clear build_design plots nearby (use x,y,z directly): " & plotRefs.join(", ") & "."
    parts.add "Fit each build_design footprint within the offered plot's WxD size shown above; never generate a design wider or deeper than its plot. If the idea needs more room, walk_to a larger clearing first instead of oversizing into terrain."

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
      let body = rawIdeas["Fresh ideas for open plots: ".len .. ^1]
      let dotIdx = body.find('.')
      let head = if dotIdx >= 0: body[0 ..< dotIdx] else: body
      head.strip(chars = {'.', ' '})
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
  name in ["air", "cave_air", "grass", "short_grass", "tall_grass", "snow", "snow_layer", "fern", "large_fern",
    "dandelion", "poppy", "azure_bluet", "oxeye_daisy", "cornflower", "lily_of_the_valley", "pink_petals"]

proc isRailOrPathOrSign(name: string): bool =
  ## Explicitly deny minecart rails, paths, farmland, signs, slabs and stairs in build plots (#135 friction).
  name == "rail" or name == "powered_rail" or name == "detector_rail" or
    name == "activator_rail" or name.endsWith("_rail") or
    name == "dirt_path" or name == "farmland" or name.endsWith("_sign") or
    name.endsWith("_slab") or name.endsWith("_stairs")

proc findLocalClearPlots*(anchor: BlockPos, blockAt: proc(pos: BlockPos): string,
    maxPlots = 3, completedPlots: seq[BaseHull] = @[]): seq[tuple[x, y, z, side: int]] =
  ## Scan the bot's already-observed 9x5x9 neighborhood around `anchor` for up to `maxPlots`
  ## non-overlapping flat, dry 5x5 or 3x3 build plots so the LLM can pass verified (x,y,z) directly.
  if maxPlots <= 0:
    return @[]
  var cands: seq[tuple[dist, side, x, y, z: int]]
  for side in [5, 3]:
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
                let floorBlock = blockAt((wx, floorY - 1, wz))
                if isRailOrPathOrSign(floorBlock) or not isLocalFlatSupport(floorBlock):
                  ok = false
                  break checkPlot
                for hy in 0 .. 2:
                  if floorY + hy <= anchor.y + 2:
                    let airBlock = blockAt((wx, floorY + hy, wz))
                    if isRailOrPathOrSign(airBlock) or not isLocalClearSpace(airBlock):
                      ok = false
                      break checkPlot
          if ok:
            let
              px = anchor.x + ox
              pz = anchor.z + oz
            if overlapsBuilding((px, floorY, pz), side, side, completedPlots): continue
            let d = abs(px + half - anchor.x) + abs(pz + half - anchor.z) + 2 * abs(dy)
            cands.add (d, side, px, floorY, pz)
  cands.sort(proc(a, b: tuple[dist, side, x, y, z: int]): int =
    result = cmp(b.side, a.side) # prefer 5x5 plots before 3x3
    if result == 0: result = cmp(a.dist, b.dist)
    if result == 0: result = cmp(a.x, b.x)
    if result == 0: result = cmp(a.z, b.z))
  for c in cands:
    var overlaps = false
    for chosen in result:
      if c.x < chosen.x + chosen.side and chosen.x < c.x + c.side and
          c.z < chosen.z + chosen.side and chosen.z < c.z + c.side:
        overlaps = true
        break
    if not overlaps:
      result.add (c.x, c.y, c.z, c.side)
      if result.len >= maxPlots:
        break

proc findLocalClearPlot*(anchor: BlockPos, blockAt: proc(pos: BlockPos): string,
    completedPlots: seq[BaseHull] = @[]): Option[tuple[x, y, z, side: int]] =
  ## Scan the bot's already-observed 9x5x9 neighborhood around `anchor` for a flat, dry 5x5 or 3x3 build plot.
  let plots = findLocalClearPlots(anchor, blockAt, maxPlots = 1, completedPlots = completedPlots)
  if plots.len > 0:
    return some(plots[0])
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
