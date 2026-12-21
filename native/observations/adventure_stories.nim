## Persistent autonomous adventure stories for VR catch-ups and shared world recaps (#128).
## Records concise, authentic, privacy-safe milestones when daytime adventure skills
## (sailing, villager trading, fishing, livestock care, scenic treks) succeed,
## deduplicating by area and time window so routine repeats never clutter the journal.

import
  std/[json, math, strformat, strutils]

const
  MaxAdventureStories* = 8
  StoryDedupDist* = 24.0
  StoryDedupTicks* = 4800'i64

proc isNoopAdventureMessage*(msg: string): bool =
  let low = msg.strip().toLowerAscii()
  if low.len == 0:
    return true
  for marker in ["none needed", "no fish", "nothing caught", "no trade", "no villager",
      "no open water", "returned without", "could not", "failed", "timed out", "aborted", "no changes"]:
    if marker in low:
      return true
  false

proc makeAdventureStory*(taskKind, message: string, x, y, z: int, tick: int64): JsonNode =
  ## Turn a completed daytime adventure task into a privacy-safe journal entry, or nil for routine no-ops.
  if isNoopAdventureMessage(message):
    return nil
  var kind, label, summary: string
  case taskKind
  of "tkSailBoat":
    kind = "story:boat_voyage"
    label = "boat voyage"
    summary = "sailed across open water and docked safely on shore"
  of "tkTradeVillager":
    kind = "story:villager_trade"
    label = "village trade"
    summary = "visited a villager and traded for settlement supplies"
  of "tkFishing":
    kind = "story:fishing_nook"
    label = "fishing trip"
    summary = "fished by open water and brought back a fresh catch"
  of "tkTendLivestock":
    kind = "story:livestock_care"
    label = "pasture visit"
    summary = "fed and tended the settlement livestock"
  of "tkGoto":
    kind = "story:scenic_trek"
    label = "scenic trail"
    summary = "scouted open countryside and fresh vistas beyond base"
  else:
    return nil

  %*{
    "kind": kind,
    "label": label,
    "x": x,
    "y": y,
    "z": z,
    "summary": summary,
    "at": tick
  }

proc upsertAdventureStory*(existing: var JsonNode, entry: JsonNode): bool =
  ## Insert a bounded, deduplicated adventure story (deduped by kind within 24 blocks OR 4800 ticks).
  if entry == nil or entry.kind != JObject:
    return false
  let
    kind = entry{"kind"}.getStr("").strip().toLowerAscii()
    ex = entry{"x"}.getInt(0)
    ey = entry{"y"}.getInt(0)
    ez = entry{"z"}.getInt(0)
    at = entry{"at"}.getBiggestInt(0)
  if not kind.startsWith("story:"):
    return false
  if existing == nil or existing.kind != JArray:
    existing = newJArray()

  for i in 0 ..< existing.len:
    let item = existing[i]
    if item.kind != JObject: continue
    if item{"kind"}.getStr("").strip().toLowerAscii() != kind: continue
    let
      dx = float64(item{"x"}.getInt(0) - ex)
      dz = float64(item{"z"}.getInt(0) - ez)
      dist = sqrt(dx * dx + dz * dz)
      prevAt = item{"at"}.getBiggestInt(-999999)
      recent = (at >= prevAt and at - prevAt < StoryDedupTicks)
    if dist <= StoryDedupDist or recent:
      # Refresh timestamp/coords in place only if meaningfully newer, without adding duplicate rows.
      if at > prevAt and not recent:
        existing.elems[i] = entry
        return true
      return false

  existing.add entry
  while existing.len > MaxAdventureStories:
    existing.elems.delete(0)
  true

proc storyClauseForKind(kind, label: string): string =
  case kind
  of "story:boat_voyage": "took a boat voyage across the water"
  of "story:villager_trade": "made a supply run to trade with a villager"
  of "story:fishing_nook": "went fishing by the water"
  of "story:livestock_care": "tended the animals in our pasture"
  of "story:scenic_trek": "scouted a new scenic trail outside base"
  else:
    if label.len > 0: "went on a " & label else: ""

proc pickNewestStoryClause*(stories: JsonNode): string =
  ## Return a natural short clause for the newest adventure story (for VR welcomes).
  if stories == nil or stories.kind != JArray:
    return ""
  for i in countdown(stories.len - 1, 0):
    let s = stories[i]
    if s.kind != JObject: continue
    let
      kind = s{"kind"}.getStr("").strip().toLowerAscii()
      label = s{"label"}.getStr("").strip()
      clause = storyClauseForKind(kind, label)
    if clause.len > 0:
      return clause
  ""

proc cleanLandmarkTitle(rawKind, rawName: string): string =
  var t = rawName.strip()
  if t.len == 0:
    t = rawKind.strip().toLowerAscii()
    if t.startsWith("ascii:"): t = t[6 .. ^1]
    t = t.replace('_', ' ').strip()
  t

proc formatAdventureCatchup*(landmarks, discoveries, stories: JsonNode): string =
  ## Natural spoken/chat storytelling catch-up weaving recent adventures + newest #128 landmarks + scenic finds.
  var
    clauses: seq[string]
    seenKinds: seq[string]
  if stories != nil and stories.kind == JArray:
    for i in countdown(stories.len - 1, 0):
      let s = stories[i]
      if s.kind != JObject: continue
      let
        kind = s{"kind"}.getStr("").strip().toLowerAscii()
        label = s{"label"}.getStr("").strip()
      if not kind.startsWith("story:") or kind in seenKinds: continue
      let clause = storyClauseForKind(kind, label)
      if clause.len > 0:
        seenKinds.add kind
        clauses.add clause
        if clauses.len >= 2: break

  var
    bestBuildTitle = ""
    bestBuildBlocks = 0
    bestBuildAscii = false
  if landmarks != nil and landmarks.kind == JArray:
    for lm in landmarks:
      if lm.kind != JObject: continue
      let
        rk = lm{"kind"}.getStr("").strip().toLowerAscii()
        rn = lm{"name"}.getStr("").strip()
      if rk.len == 0 and rn.len == 0: continue
      let isAscii = rk.startsWith("ascii:")
      if isAscii or not bestBuildAscii:
        bestBuildTitle = cleanLandmarkTitle(rk, rn)
        bestBuildBlocks = max(0, lm{"blocksPlaced"}.getInt(0))
        bestBuildAscii = isAscii

  var scenicLabel = ""
  if discoveries != nil and discoveries.kind == JArray:
    for i in countdown(discoveries.len - 1, 0):
      let d = discoveries[i]
      if d.kind != JObject: continue
      let lbl = d{"label"}.getStr("").strip()
      if lbl.len > 0:
        scenicLabel = lbl
        break

  var sentences: seq[string]
  if bestBuildTitle.len > 0:
    if bestBuildBlocks > 0:
      sentences.add &"I recently finished a {bestBuildBlocks}-block {bestBuildTitle}"
    else:
      sentences.add &"I recently finished our {bestBuildTitle}"
  if clauses.len == 2:
    sentences.add &"I {clauses[0]} and {clauses[1]}"
  elif clauses.len == 1:
    sentences.add &"I {clauses[0]}"
  if scenicLabel.len > 0:
    sentences.add &"spotted {scenicLabel} nearby"

  if sentences.len == 0:
    return "I've been keeping base tidy and watching the perimeter—want to head out exploring or build something cool together?"
  if sentences.len == 1:
    return sentences[0] & ". Want me to show you around or go explore?"
  if sentences.len == 2:
    return sentences[0] & ", and " & sentences[1] & ". Want me to show you around?"
  sentences[0] & "; " & sentences[1] & ", and " & sentences[2] & ". Say 'show me somewhere cool' or 'tour' anytime!"

proc formatAdventureStoriesRecap*(stories: JsonNode, forIdle = false): string =
  ## Format up to 3 recent adventure stories for chat recaps, shared world rundowns, or idle context.
  if stories == nil or stories.kind != JArray or stories.len == 0:
    return ""
  var items: seq[string]
  let startIdx = max(0, stories.len - 3)
  for i in countdown(stories.len - 1, startIdx):
    let s = stories[i]
    if s.kind != JObject: continue
    let
      kind = s{"kind"}.getStr("").strip().toLowerAscii()
      label = s{"label"}.getStr("").strip()
      summary = s{"summary"}.getStr("").strip()
    if not kind.startsWith("story:") or label.len == 0: continue
    if s.hasKey("x") and s.hasKey("y") and s.hasKey("z"):
      let
        sx = s{"x"}.getInt
        sy = s{"y"}.getInt
        sz = s{"z"}.getInt
      if forIdle or summary.len == 0:
        items.add &"{label}@({sx},{sy},{sz})"
      else:
        items.add &"{label} at ({sx},{sy},{sz}) ({summary})"
    else:
      items.add label
  if items.len == 0:
    return ""
  if forIdle:
    return "Recent adventures: " & items.join(", ") & "."
  "Recent adventures you enjoyed: " & items.join(", ") & "."

proc formatMorningCheckin*(playerName, pitch: string, stories: JsonNode = nil): string =
  ## Compose a crisp, non-spammy dawn co-op greeting after sleeping through the night with a player online.
  let
    who = if playerName.strip().len > 0: playerName.strip() else: "friend"
    cleanPitch = pitch.strip()
    recentStory = pickNewestStoryClause(stories)
  if cleanPitch.len > 0:
    return &"Good morning, {who}! Slept through the night—{cleanPitch}"
  if recentStory.len > 0:
    return &"Good morning, {who}! Ready for a new day—yesterday I {recentStory}. Want to explore or build something fun today?"
  &"Good morning, {who}! Slept great—want to go explore or build something cool today?"
