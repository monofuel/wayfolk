## Adapt retained roads and observed blocks without making world edits.

import
  std/[options, sets, tables],
  ../[crafting_skills, lua53, lua_fields, lua_values],
  ../terrain_skills/lua_box,
  ./[lua_road_records, road_lighting, road_records]

proc observedPost(L: PState, index: cint): Option[RoadPost] =
  if L.kind(index) != TTABLE: return
  let (x, y, z) = (L.intField(index, "x"), L.intField(index, "y"), L.intField(index, "z"))
  if x.isSome and y.isSome and z.isSome:
    return some(RoadPost(x: x.get(), y: y.get(), z: z.get()))

proc readPost(L: PState, index: cint): RoadPost =
  L.observedPost(index).get()

proc includeEndpoint(L: PState, index: cint, columns: var HashSet[RoadColumn]) =
  ## Read a recorded entrance as a column, independent of its height.
  let (x, z) = (L.intField(index, "x"), L.intField(index, "z"))
  if x.isNone or z.isNone: raise newException(ValueError, "invalid road endpoint")
  columns.incl (x.get(), z.get())

proc luaRoadOccupied(L: PState): cint {.cdecl.} =
  ## Expose one occupied-column map for both road and planting callers.
  var columns: HashSet[RoadColumn]
  try:
    L.pushnil()
    while L.next(1) != 0:
      let road = L.gettop()
      columns.includeRoadTiles(L.recordedRoad(road))
      for field in ["source", "target"]:
        if L.getfield(road, field.cstring) == TTABLE: L.includeEndpoint(-1, columns)
        L.pop()
      L.pop()
    L.pushnil()
    while L.next(2) != 0:
      L.includeEndpoint(-1, columns)
      L.pop()
    L.createtable(0, columns.len.cint)
    for column in columns:
      L.pushbool(true)
      L.setfield(-2, column.columnKey().cstring)
    1
  except ValueError as failure:
    L.pushnil()
    L.pushstring(failure.msg)
    2

proc luaPendingLighting(L: PState): cint {.cdecl.} =
  var roads: seq[LightingRoad]
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TTABLE:
      roads.add LightingRoad(id: L.toString(-2), state: L.textField(-1, "state"),
        width: L.intField(-1, "width").get(0), lit: L.boolField(-1, "lit"))
    L.pop()
  L.pushRecord(pendingLighting(roads))
  1

proc luaRoadLightAnchors(L: PState): cint {.cdecl.} =
  var nodes: seq[SavedRoadTile]
  var row = 1
  while L.geti(1, row) == TTABLE:
    let post = L.readPost(-1)
    nodes.add SavedRoadTile(x: post.x, y: post.y, z: post.z)
    L.pop()
    inc row
  L.pop()
  L.pushRecord(roadLightAnchors(nodes))
  1

proc luaExistingLightPost(L: PState): cint {.cdecl.} =
  var posts: seq[RoadPost]
  var row = 1
  while L.geti(2, row) == TTABLE:
    posts.add L.readPost(-1)
    L.pop()
    inc row
  L.pop()
  L.pushRecord(existingLightPost(L.readPost(1), posts))
  1

proc protectedRoadColumn(L: PState, callback: cint, column: RoadColumn): bool =
  ## Ask the current settlement protection about one surveyed column.
  L.pushvalue(callback)
  L.pushRecord(column.x)
  L.pushRecord(column.z)
  let issue = L.call(2, 1)
  if issue != "": raise newException(LuaError, issue)
  result = L.toBool(-1)
  L.pop()

proc luaSelectRoadLightSite(L: PState): cint {.cdecl.} =
  proc unavailable(column: RoadColumn): bool =
    discard L.getfield(4, column.columnKey().cstring)
    let occupied = L.toBool(-1)
    L.pop()
    occupied or L.protectedRoadColumn(5, column)

  try:
    L.pushRecord(selectRoadLightSite(L.readBox(1, 2), L.readPost(3), unavailable))
  except ValueError, LuaError:
    L.pushnil()
    L.pushstring(getCurrentExceptionMsg())
    return 2
  1

proc hasRoadLight(L: PState, lights: cint, index: int): bool =
  ## Find the exact saved post index in a road's lighting plan.
  if L.kind(lights) != TTABLE: return false
  let table = L.absIndex(lights)
  for row in 1..L.rawLen(table).int:
    discard L.geti(table, row)
    let same = L.toInt(-1).int == index
    L.pop()
    if same: return true

proc luaBindRoadLight(L: PState): cint {.cdecl.} =
  ## Keep saved post rows intact and record each selected index once for the road.
  let count = L.rawLen(2).int
  var index = L.toInt(3).int
  if index == 0 and L.kind(4) == TTABLE:
    if count >= 32:
      L.pushbool(false)
      L.pushstring("road lighting registry is full")
      return 2
    L.pushvalue(5)
    L.setfield(4, "fence")
    index = count + 1
    L.pushvalue(4)
    L.seti(2, index)
  if index > 0 and not L.hasRoadLight(1, index):
    L.pushRecord(index)
    L.seti(1, L.rawLen(1).int + 1)
  L.pushbool(true)
  1

proc planRoadPostRelocation(L: PState): string =
  ## Stage the first safe replacement while preserving an existing relocation.
  proc occupied(column: RoadColumn): bool =
    discard L.getfield(5, column.columnKey().cstring)
    result = L.toBool(-1)
    L.pop()

  let index = L.toInt(4).int
  if index <= 0 or L.geti(3, index) != TTABLE or L.textField(-1, "state") != "complete":
    return "cannot move an unconfirmed roadside post"
  let post = L.absIndex(-1)
  let pending = L.getfield(post, "relocation") == TTABLE
  L.pop()
  if pending: return ""
  let base = L.readPost(post)
  let fence = L.textField(post, "fence")
  let site = L.readBox(1, 2)
  if not roadPostLit(fence, site.blocks.getOrDefault((base.x, base.y, base.z)),
      site.blocks.getOrDefault((base.x, base.y + 1, base.z))):
    return "owned roadside post has changed"

  var posts: seq[RoadPostSites]
  var row = 1
  while L.geti(3, row) == TTABLE:
    let current = L.readPost(-1)
    let relocation = if L.getfield(-1, "relocation") == TTABLE: some(L.readPost(-1)) else: none(RoadPost)
    L.pop(2)
    posts.add RoadPostSites(current: current, relocation: relocation)
    inc row
  L.pop()
  for candidate in roadPostRelocationSites(site, posts, index - 1, occupied):
    if not L.protectedRoadColumn(6, (candidate.x, candidate.z)):
      L.pushRecord(candidate)
      L.setfield(post, "relocation")
      return ""
  "no clear supported place beside the wider road for its torch post"

proc luaPlanRoadPostRelocation(L: PState): cint {.cdecl.} =
  ## Store the replacement only from the observed old and new sites.
  let reason =
    try: L.planRoadPostRelocation()
    except ValueError, LuaError: getCurrentExceptionMsg()
  L.pushbool(reason == "")
  if reason != "":
    L.pushstring(reason)
    return 2
  1

proc luaRoadLightNeeds(L: PState): cint {.cdecl.} =
  ## Read the prior bundle's ordered fence and torch observations during native-first reload.
  var observed: seq[RoadPostRead]
  var row = 1
  while L.geti(1, row) == TTABLE:
    observed.add RoadPostRead(plannedFence: L.textField(-1, "plannedFence"), fence: L.textField(-1, "fence"),
      lamp: L.textField(-1, "lamp"))
    L.pop()
    inc row
  L.pop()
  L.pushRecord(roadLightNeeds(observed))
  1

proc roadLightSurvey(L: PState; lights, posts: cint): Option[seq[RoadLightSurveyRow]] =
  ## Resolve every index against its current post, in the order saved for the road.
  if L.kind(lights) != TTABLE or L.kind(posts) != TTABLE: return
  var survey: seq[RoadLightSurveyRow]
  for ordinal in 1..L.rawLen(lights).int:
    discard L.geti(lights, ordinal)
    let index = L.toInt(-1).int
    L.pop()
    discard L.geti(posts, index)
    let base = L.observedPost(-1)
    if index <= 0 or base.isNone:
      L.pop()
      return
    survey.add roadLightSurveyRow(index, base.get(), L.textField(-1, "fence"))
    L.pop()
  some(survey)

proc luaRoadLightSurvey(L: PState): cint {.cdecl.} =
  ## Hand the actor only the two real reads for each retained post, leaving the plan untouched.
  let survey = L.roadLightSurvey(1, 2)
  if survey.isNone:
    L.pushnil()
    L.pushstring("cannot inspect a torch post")
    return 2
  if survey.get().len == 0:
    L.pushnil()
    L.pushstring("no unobstructed roadside site for torch posts")
    return 2
  L.pushRecord(survey.get())
  1

proc luaRoadLightApproach(L: PState): cint {.cdecl.} =
  ## Recheck the approach from the latest feet before either surveying or placing that post.
  L.pushRecord(roadLightApproach(L.readPost(1), L.numberField(2, "x"), L.numberField(2, "z")))
  1

proc roadLightSurveyNeeds(L: PState): RoadLightNeeds =
  ## Calculate stock demand only for the whole survey of the exact current post plan.
  let survey = L.roadLightSurvey(1, 2)
  if survey.isNone: return RoadLightNeeds(reason: "cannot inspect a torch post")
  let rows = survey.get()
  if L.rawLen(3).int != rows.len or L.rawLen(4).int != rows.len:
    return RoadLightNeeds(reason: "cannot inspect a torch post")
  var observed: seq[RoadPostRead]
  for i, row in rows:
    if L.geti(3, i + 1) != TTABLE:
      return RoadLightNeeds(reason: "cannot inspect a torch post")
    let planned = L.gettop()
    discard L.getfield(planned, "base")
    let base = L.observedPost(-1)
    L.pop()
    discard L.getfield(planned, "lamp")
    let lamp = L.observedPost(-1)
    L.pop()
    if L.intField(planned, "index").get(0) != row.index or base != some(row.base) or
        lamp != some(row.lamp) or L.textField(planned, "fence") != row.fence:
      return RoadLightNeeds(reason: "the roadside post changed during the supply survey")
    L.pop()
    if L.geti(4, i + 1) != TTABLE:
      return RoadLightNeeds(reason: "cannot inspect a torch post")
    let receipt = L.gettop()
    let fenceName = if L.geti(receipt, 1) == TTABLE: L.textField(-1, "block") else: ""
    L.pop()
    let lampName = if L.geti(receipt, 2) == TTABLE: L.textField(-1, "block") else: ""
    L.pop(2)
    let read = roadLightRead(row, fenceName, lampName)
    if read.isNone: return RoadLightNeeds(reason: "cannot inspect a torch post")
    observed.add read.get()
  roadLightNeeds(observed)

proc luaRoadLightSurveyNeeds(L: PState): cint {.cdecl.} =
  ## Publish exact ordered fence and torch shortfalls, or the reason the survey is unresolved.
  L.pushRecord(L.roadLightSurveyNeeds())
  1

proc luaRoadPostTarget(L: PState): cint {.cdecl.} =
  ## Decode an actual saved post without inventing a location for a missing entry.
  let base = L.observedPost(1)
  if base.isNone: L.pushnil()
  else: L.pushRecord(roadPostTarget(base.get(), L.toString(2), L.toString(3)))
  1

proc luaRoadLightComponent(L: PState): cint {.cdecl.} =
  ## Distinguish a present component, a replaceable cell and a real obstruction.
  L.pushRecord(roadLightComponent(L.toString(1), L.toString(2)))
  1

proc confirmRoadPost(L: PState): bool =
  ## Apply one exact observed fence and torch pair to its retained post.
  let index = L.toInt(3).int
  let moving = L.toBool(6)
  if index <= 0 or L.kind(5) != TTABLE: return false
  if not moving:
    discard L.getfield(1, "lights")
    if not L.hasRoadLight(-1, index): return false
  if L.geti(2, index) != TTABLE: return false
  let fence = L.textField(-1, "fence")
  if moving and L.getfield(-1, "relocation") != TTABLE: return false
  let target = L.absIndex(-1)
  let position = L.observedPost(target)
  if position.isNone or position != L.observedPost(4): return false
  var observed: Table[RoadPost, string]
  for row in 1..L.rawLen(5).int:
    discard L.geti(5, row)
    let cell = L.observedPost(-1)
    if cell.isSome: observed[cell.get()] = L.textField(-1, "block")
    L.pop()
  if not roadPostLit(position.get(), fence, observed): return false
  if moving:
    L.pushbool(true)
    L.setfield(target, "lit")
  else:
    L.pushstring("complete")
    L.setfield(target, "state")
  true

proc luaConfirmRoadPost(L: PState): cint {.cdecl.} =
  ## Record confirmation only after the observed column matches the intended post.
  L.pushbool(L.confirmRoadPost())
  1

proc luaFinishRoadLighting(L: PState): cint {.cdecl.} =
  ## Publish the whole-road result only once every planned row has completed.
  discard L.getfield(1, "lights")
  let lights = L.absIndex(-1)
  let count = L.rawLen(lights).int
  if L.textField(1, "state") != "complete" or count == 0:
    L.pushbool(false)
    return 1
  for row in 1..count:
    discard L.geti(lights, row)
    let index = L.toInt(-1).int
    L.pop()
    let complete = L.geti(2, index) == TTABLE and L.textField(-1, "state") == "complete"
    L.pop()
    if not complete:
      L.pushbool(false)
      return 1
  L.pushbool(true)
  L.setfield(1, "lit")
  L.pushbool(true)
  1

proc luaMarkReplacementFence(L: PState): cint {.cdecl.} =
  ## Checkpoint a confirmed replacement fence before attempting the lamp.
  if L.getfield(1, "relocation") != TTABLE or
      roadLightComponent(L.textField(1, "fence"), L.toString(2)) != lightPresent:
    L.pushbool(false)
  else:
    L.pushbool(true)
    L.setfield(-2, "fencePlaced")
    L.pushbool(true)
  1

proc matchesRoadPostIntent(L: PState): bool =
  ## Bind recovery to the recorded road, post index, and exact component cell.
  if L.kind(2) != TTABLE: return false
  let road = L.toString(3)
  let row = L.intField(2, "post").get(0)
  let changed = L.observedPost(2)
  if road == "" or row <= 0 or changed.isNone or L.getfield(1, "roads") != TTABLE: return false
  if L.getfield(-1, road.cstring) != TTABLE or L.getfield(1, "streetlights") != TTABLE: return false
  if L.geti(-1, row) != TTABLE: return false
  let post = L.gettop()
  let fence = L.textField(post, "fence")
  let recoveringCut = L.toBool(4)
  var base = L.observedPost(post)
  if recoveringCut:
    if L.getfield(post, "relocation") != TTABLE or not L.boolField(-1, "lit") or
        L.getfield(-1, "recovery") != TTABLE: return false
  elif L.boolField(2, "relocation"):
    discard L.getfield(post, "relocation")
    base = L.observedPost(-1)
  let item = if recoveringCut: L.textField(2, "original") else: L.textField(2, "item")
  base.isSome and roadPostTarget(base.get(), fence, item) == changed

proc luaMatchesRoadPostIntent(L: PState): cint {.cdecl.} =
  L.pushbool(L.matchesRoadPostIntent())
  1

proc luaRoadPostReceipt(L: PState): cint {.cdecl.} =
  ## Apply the shared exact placement receipt to the retained roadside target.
  let after = if L.kind(3) == TNUMBER: L.toInt(3).int else: -1
  let observed = if L.kind(2) == TTABLE: L.textField(2, "block") else: ""
  L.pushRecord(roadPostReceipt(L.textField(1, "item"), L.textField(1, "replaced"),
    observed, L.intField(1, "before").get(-1), after))
  1

proc luaRoadPostPlacementIntent(L: PState): cint {.cdecl.} =
  ## Build the saved intent only for the retained roadside component.
  let target = L.observedPost(1)
  let cell = RoadPost(x: L.toInt(7).int, y: L.toInt(8).int, z: L.toInt(9).int)
  if target.isSome:
    L.pushRecord(roadPostPlacementIntent(target.get(), cell, L.toInt(2).int, L.toBool(3),
      L.toString(4), L.toString(5), L.toInt(6).int))
  else: L.pushnil()
  1

proc luaRoadPostAttempt(L: PState): cint {.cdecl.} =
  ## Keep the staged intent until the ordinary world and inventory receipt settles.
  let failure = if L.kind(2) == TSTRING: some(L.toString(2)) else: none(string)
  let observed = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
  let receipt = case L.toString(3)
    of "wpConfirmed": some(wpConfirmed)
    of "wpUnchanged": some(wpUnchanged)
    of "wpUnknown": some(wpUnknown)
    else: none(WorkstationPlacement)
  L.pushRecord(roadPostAttempt(L.toBool(1), failure, observed, receipt))
  1

proc readRoadPostRecovery(L: PState, index: cint): RoadPostRecovery =
  ## Preserve persisted balances, unknowns and the original retry epoch.
  let index = L.absIndex(index)
  let failedAt = if L.getfield(index, "failedAt") == TNUMBER: some(L.toWholeNumber(-1).int) else: none(int)
  L.pop()
  RoadPostRecovery(torch: L.intField(index, "torch").get(0), fence: L.intField(index, "fence").get(0),
    unknownTorch: L.intField(index, "unknownTorch").get(0), unknownFence: L.intField(index, "unknownFence").get(0),
    failedAt: failedAt, remainingTorch: L.intField(index, "remainingTorch"),
    remainingFence: L.intField(index, "remainingFence"), ordinary: L.boolField(index, "ordinary"))

proc luaOldPostComponent(L: PState): cint {.cdecl.} =
  ## Compare an actual block with the retained old road-post component.
  L.pushRecord(oldPostComponent(L.toString(1), L.toString(2)))
  1

proc luaOldRoadPostWork(L: PState): cint {.cdecl.} =
  ## Provide ordered cut intents for the retained original post.
  L.pushRecord(oldRoadPostWork(L.readPost(1), L.textField(1, "fence"), L.toInt(2).int))
  1

proc luaOldRoadPostStances(L: PState): cint {.cdecl.} =
  ## Filter the original side approaches against the scanned footing and clearance.
  try:
    L.pushRecord(oldRoadPostStances(L.readSparseCells(1), L.readPost(2)))
  except ValueError:
    L.pushnil()
    L.pushstring(getCurrentExceptionMsg())
    return 2
  1

proc observedOldPostDrop(L: PState; old: RoadPost; fence: string): bool =
  ## Retain a matching drop while its location is unresolved.
  if L.textField(-1, "item") notin ["torch", fence]: return false
  let drop = L.absIndex(-1)
  let knownX = L.getfield(drop, "x") == TNUMBER
  let knownZ = L.getfield(drop, "z") == TNUMBER
  result = not knownX or not knownZ or old.inOldRoadPostDropScope(L.toNumber(-2), L.toNumber(-1))
  L.pop(2)

proc luaOldRoadPostDropsPresent(L: PState): cint {.cdecl.} =
  ## Look for actual matching drops within the retained pickup scope.
  let old = L.readPost(1)
  let fence = L.textField(1, "fence")
  for row in 1..L.rawLen(2).int:
    discard L.geti(2, row)
    let matches = L.observedOldPostDrop(old, fence)
    L.pop()
    if matches:
      L.pushbool(true)
      return 1
  L.pushbool(false)
  1

proc luaPlanRoadPostRecovery(L: PState): cint {.cdecl.} =
  ## Journal the two old components using the actor's physical inventory observation.
  let previous = if L.kind(1) == TTABLE: some(L.readRoadPostRecovery(1)) else: none(RoadPostRecovery)
  L.pushRecord(planRoadPostRecovery(previous, L.toString(2), L.toString(3), L.toString(4),
    L.toInt(5).int, L.toInt(6).int))
  1

proc luaRoadPostShortfall(L: PState): cint {.cdecl.} =
  ## Present the exact physical recovery deficit to the movement adapter.
  L.pushRecord(roadPostShortfall(L.readRoadPostRecovery(1), L.toInt(2).int, L.toInt(3).int))
  1

proc luaRetryRoadPostRecovery(L: PState): cint {.cdecl.} =
  ## Retain the timed retry in the original recovery row for the next attempt.
  let retry = retryRoadPostRecovery(L.readRoadPostRecovery(1), L.toInt(2).int, L.toInt(3).int, L.toWholeNumber(4).int)
  if retry.isNone:
    L.pushnil()
    return 1
  let next = retry.get()
  L.pushRecord(next.failedAt)
  L.setfield(1, "failedAt")
  L.pushRecord(next.remainingTorch)
  L.setfield(1, "remainingTorch")
  L.pushRecord(next.remainingFence)
  L.setfield(1, "remainingFence")
  L.pushbool(next.inspectSource)
  1

proc luaFinishRoadPostRelocation(L: PState): cint {.cdecl.} =
  ## Move the retained row and attach any observed shortfall in one update.
  discard L.getfield(1, "relocation")
  let destination = L.readPost(-1)
  discard L.getfield(-1, "recovery")
  let issue = roadPostRecoveryIssue(L.readRoadPostRecovery(-1), L.toInt(2).int, L.toInt(3).int, L.toWholeNumber(4).int)
  L.pop(2)
  if issue.isSome:
    let missing = issue.get()
    L.pushRecord(L.intField(1, "unconfirmedTorch").get(0) + missing.torchShortfall)
    L.setfield(1, "unconfirmedTorch")
    L.pushRecord(L.intField(1, "unconfirmedFence").get(0) + missing.fenceShortfall)
    L.setfield(1, "unconfirmedFence")
    L.pushRecord(missing)
    L.setfield(1, "recoveryIssue")
  for (field, coordinate) in [("x", destination.x), ("y", destination.y), ("z", destination.z)]:
    L.pushRecord(coordinate)
    L.setfield(1, field.cstring)
  L.pushnil()
  L.setfield(1, "relocation")
  L.pushstring("complete")
  L.setfield(1, "state")
  L.pushRecord(issue)
  1

proc registerRoadLighting*(L: PState) =
  L.register("nativeRoadOccupied", luaRoadOccupied)
  L.register("nativePendingLighting", luaPendingLighting)
  L.register("nativeRoadLightAnchors", luaRoadLightAnchors)
  L.register("nativeExistingLightPost", luaExistingLightPost)
  L.register("nativeSelectRoadLightSite", luaSelectRoadLightSite)
  L.register("nativeBindRoadLight", luaBindRoadLight)
  L.register("nativePlanRoadPostRelocation", luaPlanRoadPostRelocation)
  L.register("nativeRoadLightNeeds", luaRoadLightNeeds)
  L.register("nativeRoadLightSurvey", luaRoadLightSurvey)
  L.register("nativeRoadLightApproach", luaRoadLightApproach)
  L.register("nativeRoadLightSurveyNeeds", luaRoadLightSurveyNeeds)
  L.register("nativeRoadPostTarget", luaRoadPostTarget)
  L.register("nativeRoadLightComponent", luaRoadLightComponent)
  L.register("nativeConfirmRoadPost", luaConfirmRoadPost)
  L.register("nativeFinishRoadLighting", luaFinishRoadLighting)
  L.register("nativeMarkReplacementFence", luaMarkReplacementFence)
  L.register("nativeMatchesRoadPostIntent", luaMatchesRoadPostIntent)
  L.register("nativeRoadPostReceipt", luaRoadPostReceipt)
  L.register("nativeRoadPostPlacementIntent", luaRoadPostPlacementIntent)
  L.register("nativeRoadPostAttempt", luaRoadPostAttempt)
  L.register("nativeOldPostComponent", luaOldPostComponent)
  L.register("nativeOldRoadPostWork", luaOldRoadPostWork)
  L.register("nativeOldRoadPostStances", luaOldRoadPostStances)
  L.register("nativeOldRoadPostDropsPresent", luaOldRoadPostDropsPresent)
  L.register("nativePlanRoadPostRecovery", luaPlanRoadPostRecovery)
  L.register("nativeRoadPostShortfall", luaRoadPostShortfall)
  L.register("nativeRetryRoadPostRecovery", luaRetryRoadPostRecovery)
  L.register("nativeFinishRoadPostRelocation", luaFinishRoadPostRelocation)
