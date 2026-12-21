## Persistent scenic world discovery journal, build recap, and guided tour stop planner (#128).
## Scans only the bot's existing local 9x5x9 perception grid (no forced chunk loads or world edits)
## and keeps all labels privacy-safe (sanitized kinds and terrain features, never raw player labels).

import
  std/[json, math, options, strformat, strutils],
  ../bot/types,
  ./adventure_stories

const
  MaxDiscoveries* = 12
  MaxRecapItems* = 6
  MaxTourStops* = 6
  DiscoveryDedupKindDist = 18.0
  DiscoveryDedupAnyDist = 12.0

proc sanitizeJournalKind*(raw: string): string =
  ## Keep only safe lowercase identifier characters so private free-form labels never enter prompts.
  let low = raw.strip().toLowerAscii()
  for ch in low:
    if ch in {'a'..'z', '0'..'9', '_', ':'}:
      result.add ch
    elif ch in {' ', '-'} and result.len > 0 and result[^1] != '_':
      result.add '_'
  result = result.strip(chars = {'_', ':'})

proc friendlyDesignName*(rawKind: string): string =
  ## Turn a sanitized landmark/design kind (e.g. "ascii:lakeside_gazebo" or "bookmark:sunset_ridge") into natural English.
  var clean = sanitizeJournalKind(rawKind)
  if clean.startsWith("ascii:"):
    clean = clean[6 .. ^1]
  elif clean.startsWith("bookmark:"):
    clean = clean[9 .. ^1]
  clean = clean.replace('_', ' ').strip()
  if clean.len == 0:
    return "landmark"
  clean

proc isWaterBlock(name: string): bool =
  name in ["water", "flowing_water", "kelp", "kelp_plant", "seagrass", "tall_seagrass", "bubble_column"]

proc isShoreOrGround(name: string): bool =
  name in ["grass_block", "sand", "red_sand", "gravel", "clay", "dirt", "coarse_dirt",
    "rooted_dirt", "podzol", "mud", "moss_block", "snow_block", "mycelium"]

proc isNaturalLog(name: string): bool =
  name.endsWith("_log") and not name.startsWith("stripped_")

proc isNaturalLeaf(name: string): bool =
  name.endsWith("_leaves")

proc isNaturalRock(name: string): bool =
  name in ["stone", "deepslate", "tuff", "andesite", "granite", "diorite", "calcite",
    "dripstone_block", "pointed_dripstone", "coal_ore", "iron_ore", "copper_ore",
    "deepslate_coal_ore", "deepslate_iron_ore", "deepslate_copper_ore"]

proc isNaturalOre(name: string): bool =
  name.endsWith("_ore")

proc isAirLike(name: string): bool =
  name in ["air", "cave_air", "void_air"]

proc hasNearbyDiscovery(existing: JsonNode, kind: string, x, z: int): bool =
  ## Prevent spamming duplicate discoveries along the same riverbank, ridge, or grove.
  if existing == nil or existing.kind != JArray:
    return false
  for item in existing:
    if item.kind != JObject or not item.hasKey("x") or not item.hasKey("z"):
      continue
    let
      dx = float64(item{"x"}.getInt - x)
      dz = float64(item{"z"}.getInt - z)
      dist = sqrt(dx * dx + dz * dz)
      sameKind = sanitizeJournalKind(item{"kind"}.getStr) == kind
    if (sameKind and dist <= DiscoveryDedupKindDist) or dist <= DiscoveryDedupAnyDist:
      return true
  false

proc detectScenicDiscovery*(bot: BlockPos, nonOverworld, nearStructure: bool,
    home: Option[BlockPos], village: Option[tuple[x, z: int]], existing: JsonNode,
    tick: int64, blockAt: proc(pos: BlockPos): string): Option[JsonNode] =
  ## Classify an interesting scenic feature from the bot's local 9x5x9 perception grid.
  if nonOverworld:
    return none(JsonNode)

  if village.isSome:
    let
      v = village.get()
      vdx = float64(v.x - bot.x)
      vdz = float64(v.z - bot.z)
    if vdx * vdx + vdz * vdz <= 24.0 * 24.0 and not hasNearbyDiscovery(existing, "village", bot.x, bot.z):
      return some(%*{
        "kind": "village",
        "label": "nearby village",
        "x": bot.x, "y": bot.y, "z": bot.z,
        "summary": "settled village outpost with roads and trading spots",
        "at": tick
      })

  var
    waterCount, shoreCount, logCount, leafCount, rockCount, oreCount, caveRoofAir, skyOpen = 0

  for dy in -2 .. 2:
    for dz in -4 .. 4:
      for dx in -4 .. 4:
        let b = blockAt((bot.x + dx, bot.y + dy, bot.z + dz))
        if b.len == 0: continue
        if isWaterBlock(b): inc waterCount
        elif isShoreOrGround(b): inc shoreCount
        elif isNaturalLog(b): inc logCount
        elif isNaturalLeaf(b): inc leafCount
        if isNaturalRock(b): inc rockCount
        if isNaturalOre(b): inc oreCount
        if dy == 2 and isAirLike(b):
          inc skyOpen
        if dy in 0 .. 1 and isAirLike(b):
          let roof = blockAt((bot.x + dx, bot.y + 2, bot.z + dz))
          if isNaturalRock(roof):
            inc caveRoofAir

  var kind, label, summary: string
  if home.isSome and not nearStructure and bot.y >= home.get().y + 8 and skyOpen >= 20 and shoreCount + rockCount >= 6:
    kind = "overlook"
    label = "highland overlook"
    summary = "elevated vista overlooking the surrounding terrain"
  elif waterCount >= 6 and shoreCount >= 6:
    kind = "waterfront"
    label = "scenic waterfront"
    summary = "open water shoreline great for a dock, bridge, or fishing spot"
  elif waterCount >= 18:
    kind = "waterfront"
    label = "open sea"
    summary = "wide open water great for boating, a pier, or coastal exploration"
  elif not nearStructure and ((rockCount >= 10 and caveRoofAir >= 4) or (oreCount >= 2 and rockCount >= 8)):
    kind = "cave_mouth"
    label = "natural cave opening"
    summary = "stone overhang and cave mouth worth lighting and exploring"
  elif not nearStructure and logCount >= 4 and leafCount >= 6 and shoreCount >= 6:
    kind = "grove"
    label = "woodland grove"
    summary = "shaded forest clearing surrounded by natural trees"
  else:
    return none(JsonNode)

  if hasNearbyDiscovery(existing, kind, bot.x, bot.z):
    return none(JsonNode)

  some(%*{
    "kind": kind,
    "label": label,
    "x": bot.x, "y": bot.y, "z": bot.z,
    "summary": summary,
    "at": tick
  })

proc appendDiscovery*(existing: var JsonNode, entry: JsonNode): bool =
  ## Append a non-duplicate discovery to the bounded journal array.
  if entry == nil or entry.kind != JObject:
    return false
  let kind = sanitizeJournalKind(entry{"kind"}.getStr)
  if kind.len == 0 or not entry.hasKey("x") or not entry.hasKey("z"):
    return false
  if existing == nil or existing.kind != JArray:
    existing = newJArray()
  if hasNearbyDiscovery(existing, kind, entry{"x"}.getInt, entry{"z"}.getInt):
    return false
  existing.add entry
  while existing.len > MaxDiscoveries:
    existing.elems.delete(0)
  true

proc makePlayerBookmark*(rawLabel: string, x, y, z: int, tick: int64): JsonNode =
  ## Create a privacy-safe, bounded player-requested spot bookmark for recaps and guided tours.
  var slug = sanitizeJournalKind(rawLabel).replace(":", "_").strip(chars = {'_'})
  if slug.len > 32:
    slug = slug[0 ..< 32].strip(chars = {'_'})
  if slug.len == 0:
    slug = "saved_spot"
  let
    cleanKind = "bookmark:" & slug
    label = friendlyDesignName(cleanKind)
  %*{
    "kind": cleanKind,
    "label": label,
    "x": x,
    "y": y,
    "z": z,
    "summary": "a favorite spot we bookmarked together",
    "playerBookmark": true,
    "at": tick
  }

proc upsertPlayerBookmark*(existing: var JsonNode, entry: JsonNode): bool =
  ## Insert or update a player-bookmarked spot in bounded FIFO order, deduplicating by kind or within 8 blocks.
  if entry == nil or entry.kind != JObject:
    return false
  let cleanKind = sanitizeJournalKind(entry{"kind"}.getStr)
  if not cleanKind.startsWith("bookmark:") or not entry.hasKey("x") or not entry.hasKey("y") or not entry.hasKey("z"):
    return false
  if existing == nil or existing.kind != JArray:
    existing = newJArray()
  let
    ex = entry{"x"}.getInt
    ey = entry{"y"}.getInt
    ez = entry{"z"}.getInt
  for i in 0 ..< existing.len:
    let item = existing[i]
    if item.kind != JObject: continue
    let itemKind = sanitizeJournalKind(item{"kind"}.getStr)
    let nearBookmark = itemKind.startsWith("bookmark:") and
      item.hasKey("x") and item.hasKey("y") and item.hasKey("z") and
      abs(item{"x"}.getInt - ex) <= 8 and abs(item{"y"}.getInt - ey) <= 6 and abs(item{"z"}.getInt - ez) <= 8
    if itemKind == cleanKind or nearBookmark:
      existing.elems[i] = entry
      return true
  existing.add entry
  while existing.len > MaxDiscoveries:
    existing.elems.delete(0)
  true

proc makeBuiltLandmark*(rawKind: string, x, y, z, blocksPlaced: int, tick: int64): JsonNode =
  ## Create a privacy-safe built landmark record with friendly title, block count, and tour blurb.
  let cleanKind = sanitizeJournalKind(rawKind)
  if cleanKind.len == 0:
    return nil
  let
    title = friendlyDesignName(cleanKind)
    placed = max(0, blocksPlaced)
    blurb =
      if cleanKind.startsWith("ascii:"):
        if placed > 0: &"I designed and built this {placed}-block {title} in survival!"
        else: &"I designed and built this {title} in survival!"
      else:
        if placed > 0: &"I built this {placed}-block {title} in survival!"
        else: &"Here's the {title} I put together!"
  %*{
    "name": title,
    "kind": cleanKind,
    "x": x,
    "y": y,
    "z": z,
    "blocksPlaced": placed,
    "blurb": blurb,
    "at": tick
  }

proc upsertBuiltLandmark*(existing: var JsonNode, entry: JsonNode): bool =
  ## Insert or update a built landmark in bounded FIFO order, deduplicating same kind or near-identical site.
  if entry == nil or entry.kind != JObject:
    return false
  let cleanKind = sanitizeJournalKind(entry{"kind"}.getStr)
  if cleanKind.len == 0:
    return false
  if existing == nil or existing.kind != JArray:
    existing = newJArray()
  let
    hasCoords = entry.hasKey("x") and entry.hasKey("y") and entry.hasKey("z")
    ex = entry{"x"}.getInt
    ey = entry{"y"}.getInt
    ez = entry{"z"}.getInt
  for i in 0 ..< existing.len:
    let item = existing[i]
    if item.kind != JObject: continue
    let itemKind = sanitizeJournalKind(item{"kind"}.getStr)
    let sameCoords = hasCoords and item.hasKey("x") and item.hasKey("y") and item.hasKey("z") and
      abs(item{"x"}.getInt - ex) <= 3 and abs(item{"y"}.getInt - ey) <= 3 and abs(item{"z"}.getInt - ez) <= 3
    if itemKind == cleanKind or (sameCoords and itemKind.startsWith("ascii:") and cleanKind.startsWith("ascii:")):
      existing.elems[i] = entry
      return true
  existing.add entry
  while existing.len > MaxDiscoveries:
    existing.elems.delete(0)
  true

proc formatJournalRecap*(landmarks, discoveries: JsonNode, forIdle = false,
    stories: JsonNode = nil): string =
  ## Format a compact, privacy-safe recap of recent builds and scenic discoveries.
  var parts: seq[string]

  if landmarks != nil and landmarks.kind == JArray and landmarks.len > 0:
    var builds: seq[string]
    let startIdx = max(0, landmarks.len - MaxRecapItems)
    for i in startIdx ..< landmarks.len:
      let lm = landmarks[i]
      if lm.kind != JObject: continue
      let rawKind = sanitizeJournalKind(lm{"kind"}.getStr)
      if rawKind.len == 0: continue
      let
        label = friendlyDesignName(rawKind)
        blocks = lm{"blocksPlaced"}.getInt(0)
      if lm.hasKey("x") and lm.hasKey("y") and lm.hasKey("z"):
        let
          lx = lm{"x"}.getInt
          ly = lm{"y"}.getInt
          lz = lm{"z"}.getInt
        if forIdle:
          builds.add &"{rawKind}@({lx},{ly},{lz})"
        elif blocks > 0:
          builds.add &"{label} ({blocks} blocks) at ({lx},{ly},{lz})"
        else:
          builds.add &"{label} at ({lx},{ly},{lz})"
      else:
        builds.add label
    if builds.len > 0:
      if forIdle:
        parts.add "Recent builds: " & builds.join(", ") & "."
      else:
        parts.add "Recent builds you completed (can show via give_tour): " & builds.join(", ") & "."

  if discoveries != nil and discoveries.kind == JArray and discoveries.len > 0:
    var found: seq[string]
    let startIdx = max(0, discoveries.len - MaxRecapItems)
    for i in startIdx ..< discoveries.len:
      let d = discoveries[i]
      if d.kind != JObject: continue
      let kind = sanitizeJournalKind(d{"kind"}.getStr)
      if kind.len == 0: continue
      let
        label = d{"label"}.getStr(friendlyDesignName(kind)).strip()
        summary = d{"summary"}.getStr("").strip()
      if d.hasKey("x") and d.hasKey("y") and d.hasKey("z"):
        let
          dx = d{"x"}.getInt
          dy = d{"y"}.getInt
          dz = d{"z"}.getInt
        if forIdle or summary.len == 0:
          found.add &"{label}@({dx},{dy},{dz})"
        else:
          found.add &"{label} at ({dx},{dy},{dz}) ({summary})"
      else:
        found.add label
    if found.len > 0:
      if forIdle:
        parts.add "Scenic discoveries (good spots to revisit or build bridges, docks, overlooks, or markers): " & found.join(", ") & "."
      else:
        parts.add "Scenic discoveries you found exploring (can show via give_tour): " & found.join(", ") & "."

  let storyLine = formatAdventureStoriesRecap(stories, forIdle)
  if storyLine.len > 0:
    parts.add storyLine

  parts.join(" ")

proc queryMatchesStop(query, kind, label: string, isDiscovery: bool): bool =
  ## Match targeted tour requests like "gazebo", "river", "overlook", "cave", or "builds".
  let q = query.strip().toLowerAscii()
  if q.len == 0:
    return false
  let
    k = kind.toLowerAscii()
    l = label.toLowerAscii()
  if q in k or q in l:
    return true
  if q in ["builds", "build", "landmarks", "landmark"] and not isDiscovery:
    return true
  if q in ["discoveries", "discovery", "scenic", "nature", "sights"] and isDiscovery:
    return true
  if k.startsWith("bookmark:") and (q in ["bookmark", "bookmarks", "saved", "marked", "favorite", "spot", "my build"] or "bookmark" in q or "saved" in q or "marked" in q):
    return true
  if k == "waterfront" and (q in ["river", "lake", "water", "shore", "beach", "dock", "pond", "ocean", "sea"] or "water" in q or "river" in q or "lake" in q or "ocean" in q):
    return true
  if k == "overlook" and (q in ["hill", "ridge", "vista", "view", "cliff", "highland"] or "overlook" in q or "vista" in q):
    return true
  if k == "grove" and (q in ["forest", "woods", "trees", "woodland", "clearing"] or "grove" in q or "forest" in q):
    return true
  if k == "cave_mouth" and (q in ["cave", "cavern", "grotto", "mine"] or "cave" in q):
    return true
  for token in q.splitWhitespace():
    if token.len >= 3 and (token in k or token in l):
      return true
  false

proc planTourStops*(landmarks, discoveries: JsonNode, query: string,
    botX, botY, botZ: float64): JsonNode =
  ## Build an ordered, bounded tour stop list combining builds and scenic discoveries.
  var allStops: seq[JsonNode]

  if landmarks != nil and landmarks.kind == JArray:
    for lm in landmarks:
      if lm.kind != JObject or not lm.hasKey("x") or not lm.hasKey("y") or not lm.hasKey("z"):
        continue
      let rawKind = sanitizeJournalKind(lm{"kind"}.getStr)
      if rawKind.len == 0: continue
      let
        displayName = friendlyDesignName(rawKind)
        blocks = lm{"blocksPlaced"}.getInt(0)
      let blurb =
        if rawKind.startsWith("ascii:"):
          if blocks > 0: &"I designed and built this {blocks}-block {displayName} in survival!"
          else: "Here's the " & displayName & " I put together!"
        elif lm.hasKey("blurb") and lm{"blurb"}.kind == JString and lm{"blurb"}.getStr.strip.len > 0:
          lm{"blurb"}.getStr.strip
        elif blocks > 0:
          &"I built this {blocks}-block {displayName} in survival!"
        else:
          "Here's the " & displayName & " I put together!"
      var stop = %*{
        "name": displayName,
        "kind": rawKind,
        "x": lm{"x"}.getInt,
        "y": lm{"y"}.getInt,
        "z": lm{"z"}.getInt,
        "blurb": blurb,
        "isDiscovery": false
      }
      if lm.hasKey("sign") and lm{"sign"}.kind == JObject:
        stop["sign"] = lm{"sign"}
      if lm.hasKey("plaque") and lm{"plaque"}.kind == JArray:
        stop["plaque"] = lm{"plaque"}
      allStops.add stop

  if discoveries != nil and discoveries.kind == JArray:
    for d in discoveries:
      if d.kind != JObject or not d.hasKey("x") or not d.hasKey("y") or not d.hasKey("z"):
        continue
      let kind = sanitizeJournalKind(d{"kind"}.getStr)
      if kind.len == 0: continue
      let
        label = d{"label"}.getStr(friendlyDesignName(kind)).strip()
        summary = d{"summary"}.getStr("a scenic spot I scouted nearby").strip()
        blurb =
          if kind.startsWith("bookmark:"):
            &"Here's {label} — the spot you asked me to remember!"
          else:
            "I found this " & label & " while exploring — " & summary & "."
      allStops.add %*{
        "name": label,
        "kind": kind,
        "x": d{"x"}.getInt,
        "y": d{"y"}.getInt,
        "z": d{"z"}.getInt,
        "blurb": blurb,
        "isDiscovery": true
      }

  let cleanQuery = query.strip().toLowerAscii()
  if cleanQuery in ["newest", "latest", "newest_build", "latest_build"]:
    var newestAscii, newestAny: JsonNode = nil
    for i in countdown(allStops.len - 1, 0):
      let s = allStops[i]
      if s{"isDiscovery"}.getBool: continue
      let k = s{"kind"}.getStr
      if k.startsWith("ascii:"):
        newestAscii = s
        break
      if newestAny == nil:
        newestAny = s
    result = newJArray()
    if newestAscii != nil:
      result.add newestAscii
      return result
    if newestAny != nil:
      result.add newestAny
      return result
    return result

  if cleanQuery in ["cool", "scenic_cool", "somewhere_cool"]:
    var standoutScenic, standoutBookmark, newestAscii, fallbackAny: JsonNode = nil
    for i in countdown(allStops.len - 1, 0):
      let
        s = allStops[i]
        k = s{"kind"}.getStr
        isDisc = s{"isDiscovery"}.getBool
      if isDisc and not k.startsWith("bookmark:") and standoutScenic == nil:
        standoutScenic = s
      elif isDisc and k.startsWith("bookmark:") and standoutBookmark == nil:
        standoutBookmark = s
      elif (not isDisc) and k.startsWith("ascii:") and newestAscii == nil:
        newestAscii = s
      if fallbackAny == nil:
        fallbackAny = s
    result = newJArray()
    for cand in [standoutScenic, standoutBookmark, newestAscii, fallbackAny]:
      if cand != nil:
        var dup = false
        for prev in result:
          if prev{"x"}.getInt == cand{"x"}.getInt and prev{"y"}.getInt == cand{"y"}.getInt and
              prev{"z"}.getInt == cand{"z"}.getInt:
            dup = true
            break
        if not dup:
          result.add cand
          if result.len >= 2: break
    return result

  var pool: seq[JsonNode]
  if cleanQuery.len > 0:
    for s in allStops:
      if queryMatchesStop(cleanQuery, s{"kind"}.getStr, s{"name"}.getStr, s{"isDiscovery"}.getBool):
        pool.add s
  if pool.len == 0:
    pool = allStops

  # Greedy nearest-neighbor walking order starting from the bot's current position.
  result = newJArray()
  var
    used = newSeq[bool](pool.len)
    cx = botX
    cz = botZ
  let limit = if cleanQuery.len > 0 and pool.len < allStops.len: min(pool.len, 3) else: min(pool.len, MaxTourStops)
  for _ in 0 ..< limit:
    var
      bestIdx = -1
      bestDist2 = 1e30
    for i, s in pool:
      if used[i]: continue
      let
        dx = float64(s{"x"}.getInt) - cx
        dz = float64(s{"z"}.getInt) - cz
        d2 = dx * dx + dz * dz
      if d2 < bestDist2:
        bestDist2 = d2
        bestIdx = i
    if bestIdx < 0: break
    used[bestIdx] = true
    result.add pool[bestIdx]
    cx = float64(pool[bestIdx]{"x"}.getInt)
    cz = float64(pool[bestIdx]{"z"}.getInt)

proc formatWelcomeCatchup*(playerName: string, landmarks, discoveries: JsonNode,
    stories: JsonNode = nil): string =
  ## Compose a concise, privacy-safe VR welcome-back greeting highlighting the newest build, adventure, and/or discovery.
  ## Returns empty string when there is nothing real in the journal to share yet.
  let who = if playerName.strip().len > 0: playerName.strip() else: "friend"

  var
    bestBuildKind = ""
    bestBuildBlocks = 0
    bestBuildIsAscii = false
  if landmarks != nil and landmarks.kind == JArray:
    for lm in landmarks:
      if lm.kind != JObject: continue
      let cleanKind = sanitizeJournalKind(lm{"kind"}.getStr)
      if cleanKind.len == 0: continue
      let isAscii = cleanKind.startsWith("ascii:")
      if isAscii or not bestBuildIsAscii:
        bestBuildKind = cleanKind
        bestBuildBlocks = max(0, lm{"blocksPlaced"}.getInt(0))
        bestBuildIsAscii = isAscii

  var bestDiscLabel = ""
  if discoveries != nil and discoveries.kind == JArray:
    for i in countdown(discoveries.len - 1, 0):
      let d = discoveries[i]
      if d.kind != JObject: continue
      let dk = sanitizeJournalKind(d{"kind"}.getStr)
      if dk.len == 0: continue
      let lbl = d{"label"}.getStr(friendlyDesignName(dk)).strip()
      if lbl.len > 0:
        bestDiscLabel = lbl
        break

  let storyClause = pickNewestStoryClause(stories)

  if bestBuildKind.len == 0 and bestDiscLabel.len == 0 and storyClause.len == 0:
    return ""

  if bestBuildKind.len > 0:
    let
      title = friendlyDesignName(bestBuildKind)
      verb = if bestBuildIsAscii: "designed and built" else: "built"
      buildDesc = if bestBuildBlocks > 0: &"a {bestBuildBlocks}-block {title}" else: &"a {title}"
    if storyClause.len > 0 and bestDiscLabel.len > 0:
      return &"Welcome back, {who}! While you were away I {verb} {buildDesc}, {storyClause}, and spotted a {bestDiscLabel} — say 'give me a tour' whenever you want to check them out!"
    if storyClause.len > 0:
      return &"Welcome back, {who}! While you were away I {verb} {buildDesc} and {storyClause} — say 'give me a tour' if you want to see it!"
    if bestDiscLabel.len > 0:
      return &"Welcome back, {who}! While you were away I {verb} {buildDesc} and spotted a {bestDiscLabel} — say 'give me a tour' whenever you want to check them out!"
    return &"Welcome back, {who}! While you were away I {verb} {buildDesc} — say 'give me a tour' if you want to see it!"

  if storyClause.len > 0 and bestDiscLabel.len > 0:
    return &"Welcome back, {who}! While you were away I {storyClause} and scouted a {bestDiscLabel} nearby — say 'give me a tour' or let's go explore!"
  if storyClause.len > 0:
    return &"Welcome back, {who}! While you were away I {storyClause} — ready to build or explore together?"

  &"Welcome back, {who}! While you were away I scouted a {bestDiscLabel} nearby — say 'give me a tour' or let's go explore!"

proc evaluateVrWelcome*(botX, botZ: float64, players: seq[PlayerInfo], safeToGreet: bool,
    tick: int64, state: var JsonNode, landmarks, discoveries: JsonNode,
    stories: JsonNode = nil): tuple[greeting: string, persistDirty: bool] =
  ## Track player presence/absence and emit at most one cooldown-gated, combat-safe welcome catch-up.
  if state == nil or state.kind != JObject:
    state = newJObject()
  if not state.hasKey("lastSeen") or state["lastSeen"].kind != JObject:
    state["lastSeen"] = newJObject()
  if not state.hasKey("present") or state["present"].kind != JObject:
    state["present"] = newJObject()

  if players.len == 0:
    state["sawEmpty"] = %true
    state["present"] = newJObject()
    return ("", false)

  let
    wasPresent = state["present"]
    sawEmpty = state{"sawEmpty"}.getBool(false)
    lastGreet = if state.hasKey("lastGreetTick"): some(state["lastGreetTick"].getBiggestInt) else: none(int64)
  var
    nowPresent = newJObject()
    greeting = ""
    dirty = false

  for p in players:
    let pname = p.name.strip()
    if pname.len == 0: continue
    let
      dx = p.x - botX
      dz = p.z - botZ
    if dx * dx + dz * dz > 32.0 * 32.0: continue
    nowPresent[pname] = %true
    let alreadyHere = wasPresent.hasKey(pname) and wasPresent[pname].getBool(false)
    let hasPrev = state["lastSeen"].hasKey(pname)
    let prevSeen = if hasPrev: state["lastSeen"][pname].getBiggestInt else: -1'i64
    if not alreadyHere and greeting.len == 0:
      let wasAway = (hasPrev and (tick < prevSeen or tick - prevSeen >= 600)) or (not hasPrev and sawEmpty)
      let cooldownOk = lastGreet.isNone or tick < lastGreet.get() or tick - lastGreet.get() >= 6000
      if wasAway and cooldownOk and safeToGreet:
        let msg = formatWelcomeCatchup(pname, landmarks, discoveries, stories)
        if msg.len > 0:
          greeting = msg
          state["lastGreetTick"] = %tick
          dirty = true
    if (not hasPrev) or tick < prevSeen or tick - prevSeen >= 100:
      state["lastSeen"][pname] = %tick
      dirty = true

  state["present"] = nowPresent
  (greeting, dirty)

proc isSightKeySeen(seenKeys: JsonNode, key: string): bool =
  if seenKeys == nil:
    return false
  case seenKeys.kind
  of JObject:
    seenKeys.hasKey(key) and seenKeys[key].kind == JBool and seenKeys[key].getBool
  of JArray:
    for item in seenKeys:
      if item.kind == JString and item.getStr == key:
        return true
    false
  else:
    false

proc findNearbySightseeing*(botX, botY, botZ: float64, landmarks, discoveries: JsonNode,
    seenKeys: JsonNode = nil, radius = 14.0): Option[JsonNode] =
  ## Find the nearest unmentioned built landmark or scenic discovery within `radius` for proud co-op commentary.
  let maxDist2 = max(4.0, radius) * max(4.0, radius)
  var
    bestDist2 = maxDist2 + 1.0
    bestNode: JsonNode = nil

  if landmarks != nil and landmarks.kind == JArray:
    for lm in landmarks:
      if lm.kind != JObject or not lm.hasKey("x") or not lm.hasKey("y") or not lm.hasKey("z"):
        continue
      let cleanKind = sanitizeJournalKind(lm{"kind"}.getStr)
      if cleanKind.len == 0: continue
      let
        lx = lm{"x"}.getInt
        ly = lm{"y"}.getInt
        lz = lm{"z"}.getInt
      if abs(float64(ly) - botY) > 8.0: continue
      let
        dx = float64(lx) + 0.5 - botX
        dz = float64(lz) + 0.5 - botZ
        d2 = dx * dx + dz * dz
      if d2 > maxDist2: continue
      let key = &"{cleanKind}@{lx},{ly},{lz}"
      if isSightKeySeen(seenKeys, key): continue
      # Slight preference for original ascii:* builds over generic landmarks at similar distance.
      let score = if cleanKind.startsWith("ascii:"): d2 * 0.7 else: d2
      if score < bestDist2:
        bestDist2 = score
        let
          title = friendlyDesignName(cleanKind)
          blocks = max(0, lm{"blocksPlaced"}.getInt(0))
          commentary =
            if cleanKind.startsWith("ascii:"):
              if blocks > 0: &"We're right by the {blocks}-block {title} I designed and built in survival!"
              else: &"We're right by the {title} I designed and built in survival!"
            else:
              &"Passing our {title} right over here!"
        bestNode = %*{
          "key": key,
          "name": title,
          "kind": cleanKind,
          "x": lx, "y": ly, "z": lz,
          "isDiscovery": false,
          "commentary": commentary
        }

  if bestNode != nil:
    return some(bestNode)

  if discoveries != nil and discoveries.kind == JArray:
    for d in discoveries:
      if d.kind != JObject or not d.hasKey("x") or not d.hasKey("y") or not d.hasKey("z"):
        continue
      let cleanKind = sanitizeJournalKind(d{"kind"}.getStr)
      if cleanKind.len == 0: continue
      let
        dxPos = d{"x"}.getInt
        dyPos = d{"y"}.getInt
        dzPos = d{"z"}.getInt
      if abs(float64(dyPos) - botY) > 8.0: continue
      let
        dx = float64(dxPos) + 0.5 - botX
        dz = float64(dzPos) + 0.5 - botZ
        d2 = dx * dx + dz * dz
      if d2 > maxDist2: continue
      let key = &"{cleanKind}@{dxPos},{dyPos},{dzPos}"
      if isSightKeySeen(seenKeys, key): continue
      if d2 < bestDist2:
        bestDist2 = d2
        let
          label = d{"label"}.getStr(friendlyDesignName(cleanKind)).strip()
          summary = d{"summary"}.getStr("a cool spot I found earlier").strip()
          commentary =
            if cleanKind.startsWith("bookmark:"):
              &"Passing {label} — the spot you asked me to remember!"
            else:
              &"There's the {label} I scouted earlier — {summary}."
        bestNode = %*{
          "key": key,
          "name": label,
          "kind": cleanKind,
          "x": dxPos, "y": dyPos, "z": dzPos,
          "isDiscovery": true,
          "commentary": commentary
        }

  if bestNode != nil: some(bestNode) else: none(JsonNode)

proc discoveryMatchesScoutGoal*(kind, target: string): bool =
  ## Return true when a newly discovered scenic `kind` satisfies a co-op scouting `target`.
  let
    k = sanitizeJournalKind(kind)
    t = target.strip().toLowerAscii()
  if k.len == 0:
    return false
  if t.len == 0 or t in ["explore", "scout", "anything", "adventure"]:
    return true
  case t
  of "cave", "cavern", "grotto", "mine":
    k == "cave_mouth"
  of "village", "villagers", "town", "outpost":
    k == "village"
  of "ocean", "sea", "water", "river", "lake", "beach", "shore", "waterfront":
    k == "waterfront"
  of "overlook", "vista", "view", "hill", "ridge", "mountain":
    k == "overlook"
  of "grove", "forest", "woods", "trees":
    k == "grove"
  else:
    t in k

proc formatCoopDiscoveryCallout*(disc: JsonNode, scoutTarget = ""): string =
  ## Format a crisp, privacy-safe callout when a bot and player discover a new scenic spot together.
  if disc == nil or disc.kind != JObject:
    return ""
  let
    kind = sanitizeJournalKind(disc{"kind"}.getStr)
    label = disc{"label"}.getStr(friendlyDesignName(kind)).strip()
    summary = disc{"summary"}.getStr("").strip()
  if kind.len == 0 or label.len == 0:
    return ""
  let
    coords =
      if disc.hasKey("x") and disc.hasKey("y") and disc.hasKey("z"):
        let
          dx = disc{"x"}.getInt
          dy = disc{"y"}.getInt
          dz = disc{"z"}.getInt
        &" at ({dx}, {dy}, {dz})"
      else:
        ""
    cleanTarget = scoutTarget.strip().toLowerAscii()
  if cleanTarget.len > 0 and discoveryMatchesScoutGoal(kind, cleanTarget):
    return &"Found it! We just discovered a {label}{coords} — logged it in our journal!"
  if summary.len > 0:
    return &"Cool find! Logged this {label}{coords} — {summary}."
  &"Cool find! Logged this {label}{coords} in our journal."

proc formatSharedWorldRundown*(landmarks, discoveries: JsonNode, stories: JsonNode = nil): string =
  ## Format a crisp, privacy-safe VR rundown of original builds, player-bookmarked favorite spots,
  ## and recent scenic discoveries for natural queries like "what have we built?" or "our favorite spots".
  var
    originalBuilds: seq[string]
    otherBuilds: seq[string]
    bookmarks: seq[string]
    scenicSpots: seq[string]

  if landmarks != nil and landmarks.kind == JArray:
    for i in countdown(landmarks.len - 1, 0):
      let lm = landmarks[i]
      if lm.kind != JObject: continue
      let rawKind = sanitizeJournalKind(lm{"kind"}.getStr)
      if rawKind.len == 0: continue
      let
        title = friendlyDesignName(rawKind)
        blocks = max(0, lm{"blocksPlaced"}.getInt(0))
        coords =
          if lm.hasKey("x") and lm.hasKey("y") and lm.hasKey("z"):
            let
              lx = lm{"x"}.getInt
              ly = lm{"y"}.getInt
              lz = lm{"z"}.getInt
            &" at ({lx},{ly},{lz})"
          else:
            ""
        desc =
          if blocks > 0: &"{title} ({blocks} blocks){coords}"
          else: &"{title}{coords}"
      if rawKind.startsWith("ascii:"):
        if originalBuilds.len < 4: originalBuilds.add desc
      else:
        if otherBuilds.len < 3: otherBuilds.add desc

  if discoveries != nil and discoveries.kind == JArray:
    for i in countdown(discoveries.len - 1, 0):
      let d = discoveries[i]
      if d.kind != JObject: continue
      let rawKind = sanitizeJournalKind(d{"kind"}.getStr)
      if rawKind.len == 0: continue
      let
        label = d{"label"}.getStr(friendlyDesignName(rawKind)).strip()
        coords =
          if d.hasKey("x") and d.hasKey("y") and d.hasKey("z"):
            let
              dx = d{"x"}.getInt
              dy = d{"y"}.getInt
              dz = d{"z"}.getInt
            &" at ({dx},{dy},{dz})"
          else:
            ""
        desc = &"{label}{coords}"
      if rawKind.startsWith("bookmark:") or d{"playerBookmark"}.getBool(false):
        if bookmarks.len < 4: bookmarks.add desc
      else:
        if scenicSpots.len < 3: scenicSpots.add desc

  var parts: seq[string]
  if originalBuilds.len > 0:
    parts.add "Original builds we've put up: " & originalBuilds.join(", ") & "."
  if otherBuilds.len > 0:
    parts.add "Settlement landmarks: " & otherBuilds.join(", ") & "."
  if bookmarks.len > 0:
    parts.add "Our bookmarked favorite spots: " & bookmarks.join(", ") & "."
  if scenicSpots.len > 0:
    parts.add "Scenic discoveries: " & scenicSpots.join(", ") & "."
  let storyRecap = formatAdventureStoriesRecap(stories, forIdle = false)
  if storyRecap.len > 0:
    parts.add storyRecap

  if parts.len == 0:
    return "We haven't logged any original builds or favorite spots yet — say 'remember this spot' to bookmark a place, or tell me something cool to build!"
  parts.join(" ") & " Say 'give me a tour' whenever you want to visit them!"
