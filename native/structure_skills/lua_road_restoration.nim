## Stage, survey and settle the exact retained road floor work.

import
  std/[options, strformat],
  ../[lua53, lua_fields, lua_values],
  ../observations/queries,
  ../terrain_skills,
  ./[lua_road_records, road_grade, road_materials, road_records]

proc roadSiteReader(L: PState; index: cint): proc(cell: TerrainCell): string =
  ## Read one sparse site map after a successful whole-box observation.
  result = proc(cell: TerrainCell): string =
    if L.kind(index) != TTABLE: return ""
    let key = &"{cell.x},{cell.y},{cell.z}"
    discard L.getfield(index, key.cstring)
    result = if L.kind(-1) == TNIL: "air" else: L.toString(-1)
    L.pop()

proc luaRoadRecessibleGround(L: PState): cint {.cdecl.} =
  ## Match the observed foundation under this exact floor coordinate.
  let cell: TerrainCell = (L.toInt(2).int, L.toInt(3).int, L.toInt(4).int)
  L.pushbool(roadRecessibleGround(cell, L.roadSiteReader(1)))
  1

proc luaRoadRecession(L: PState): cint {.cdecl.} =
  ## Plan the fresh cut using one floor and support observation.
  let tile = RoadMaterialTile(x: L.intField(1, "x").get(), y: L.intField(1, "y").get(),
    z: L.intField(1, "z").get(), `block`: L.textField(1, "block"))
  L.pushRecord(roadRecession(tile, L.toBool(3), L.roadSiteReader(2)))
  1

proc luaRoadRefillAdmission(L: PState): cint {.cdecl.} =
  ## Confirm that the snapshot still shows this opening and its support.
  let cell: TerrainCell = (L.intField(1, "x").get(), L.intField(1, "y").get(), L.intField(1, "z").get())
  L.pushRecord(roadRefillAdmission(cell, L.toBool(3), L.toBool(4), L.roadSiteReader(2)))
  1

proc roadFloorMatches(L: PState; road, edit: cint; kind: RoadFloorEditKind; material: string): bool =
  ## Bind a floor edit or its raised plank to one recorded road tile.
  let (x, y, z) = (L.intField(edit, "x"), L.intField(edit, "y"), L.intField(edit, "z"))
  let removingRaised = kind == roadEditRaised
  let height = if removingRaised: 1 else: 0
  x.isSome and y.isSome and z.isSome and (not removingRaised or L.boolField(road, "raised")) and
    roadFloorMatches(L.recordedRoad(road), (x.get(), y.get() - height, z.get()), material)

proc luaRoadFloorMatches(L: PState): cint {.cdecl.} =
  ## Match retained road coordinates and the intended surface.
  let kind = roadFloorEditKind(L.textField(2, "kind")).get(roadEditGround)
  L.pushbool(L.roadFloorMatches(1, 2, kind, L.textField(2, "material")))
  1

proc roadRestorations(L: PState, road, allRoads: cint, spur: bool): seq[SavedRoadTile] =
  ## Decode the current grade journal or the no-longer-used part of a prior route.
  let material = L.textField(road, "block")
  if spur:
    if L.boolField(road, "spurRetired"): return
    let previous = readRoadTiles([L.textField(road, "previousRoute"), L.textField(road, "previousShoulder"),
      L.textField(road, "previousRetained")], some(material))
    var kept: seq[SavedRoadTile]
    if L.kind(allRoads) == TTABLE:
      L.pushnil()
      while L.next(allRoads) != 0:
        kept.add L.recordedRoad(-1)
        L.pop()
    discard L.getfield(road, "retired")
    let retired = L.roadKeySet(L.absIndex(-1))
    L.pop()
    return pendingRoadSpur(previous, kept, retired)
  var cells: seq[RoadGradeCell]
  if L.getfield(road, "grade") == TTABLE:
    let grade = L.absIndex(-1)
    L.pushnil()
    while L.next(grade) != 0:
      let (x, y, z) = L.roadPosition(-1)
      cells.add RoadGradeCell(x: x, y: y, z: z, done: L.boolField(-1, "done"))
      L.pop()
  L.pop()
  result = pendingRoadGrade(cells, material)

proc luaRoadRestorations(L: PState): cint {.cdecl.} =
  ## Present pending cells in the original grade or spur to the executor.
  L.pushRecord(L.roadRestorations(1, 2, L.toBool(3)))
  1

proc luaBeginRoadRestoration(L: PState): cint {.cdecl.} =
  ## Start a disposable pass over the saved grade or obsolete spur without changing its journal.
  L.createtable(0, 5)
  let work = L.gettop()
  L.pushRecord(L.roadRestorations(1, 2, L.toBool(3)))
  L.setfield(work, "cells")
  L.createtable(0, 0)
  L.setfield(work, "cuts")
  L.pushbool(L.toBool(3))
  L.setfield(work, "spur")
  L.pushinteger(0)
  L.setfield(work, "surveyed")
  L.pushinteger(0)
  L.setfield(work, "restored")
  1

proc restorationCursor(L: PState; work: cint): RoadRestorationCursor =
  ## Read the two positions from this active restoration pass.
  RoadRestorationCursor(surveyed: L.intField(work, "surveyed").get(),
    restored: L.intField(work, "restored").get())

proc pushRoadRestorationCell(L: PState; work: cint; cutting: bool): Option[int] =
  ## Leave the original cell on the stack so its receipt can be matched after a yield.
  discard L.getfield(work, "cells")
  let cells = L.rawLen(-1).int
  let cursor = L.restorationCursor(work)
  if cutting: discard L.getfield(work, "cuts")
  let ordinal = if cutting: nextRoadRestorationCut(cursor, cells, L.rawLen(-1).int)
    else: nextRoadRestorationSurvey(cursor, cells)
  if ordinal.isSome and L.geti(-1, ordinal.get()) == TTABLE:
    result = ordinal

proc luaNextRoadRestorationCell(L: PState): cint {.cdecl.} =
  ## Expose the next surveyed or queued cut cell without advancing either cursor.
  if L.pushRoadRestorationCell(1, L.toBool(2)).isNone: L.pushnil()
  1

proc luaRoadRestorationDemand(L: PState): cint {.cdecl.} =
  ## Quote the exact dirt demand implied by the completed survey.
  discard L.getfield(1, "cells")
  discard L.getfield(1, "cuts")
  L.pushRecord(roadRestorationDemand(L.restorationCursor(1), L.rawLen(-2).int, L.rawLen(-1).int))
  1

proc luaAdvanceRoadRestorationCut(L: PState): cint {.cdecl.} =
  ## Retire only the current queued cell after the executor has settled its floor receipt.
  let next = L.pushRoadRestorationCell(1, true)
  let matched = next.isSome and L.rawEqual(-1, 2) != 0
  if matched:
    L.pushinteger(next.get())
    L.setfield(1, "restored")
  L.pushbool(matched)
  1

proc luaRecordRestoredRoadCell(L: PState): cint {.cdecl.} =
  ## Retain exact progress for one physically restored grade or retired spur.
  let
    (x, y, z) = L.roadPosition(2)
    key = SavedRoadTile(x: x, y: y, z: z).positionKey()
    spur = L.toBool(3)
  if spur:
    discard L.getfield(1, "retired")
    L.pushbool(true)
    L.setfield(-2, key.cstring)
  else:
    discard L.getfield(1, "grade")
    discard L.getfield(-1, key.cstring)
    L.pushbool(true)
    L.setfield(-2, "done")
  L.pushRecord(roadRestorationProgress(L.textField(1, "id"), spur))
  1

proc luaFinishRoadRestorations(L: PState): cint {.cdecl.} =
  ## Commit route encodings together after the actual floor or spur work has finished.
  if L.toBool(2):
    L.pushbool(true)
    L.setfield(1, "spurRetired")
  else:
    const segments = ["route".cstring, "shoulder", "retained"]
    let
      material = L.optionalTextField(1, "block")
      kept = L.roadKeySet(3)
      floor = L.toInt(4).int
    var restored: array[segments.len, string]
    try:
      for i, segment in segments:
        restored[i] = levelRoadSegment(L.textField(1, segment), material, kept, floor)
    except ValueError as failure:
      L.pushnil()
      L.pushstring(failure.msg)
      return 2
    for i, segment in segments:
      L.pushstring(restored[i])
      L.setfield(1, segment)
    L.pushbool(true)
    L.setfield(1, "levelled")
    L.pushinteger(0)
    L.setfield(1, "progress")
  L.pushbool(true)
  1

proc roadRestorationMatches(L: PState; road, roads, edit: cint): bool =
  ## Match both the retained cell and the original slab, leaving shared roads alone.
  let (x, y, z) = (L.intField(edit, "x"), L.intField(edit, "y"), L.intField(edit, "z"))
  if x.isNone or y.isNone or z.isNone: return false
  let
    position = (x.get(), y.get(), z.get())
    spur = L.boolField(edit, "spur")
  var matches = roadTileMatches(
    L.roadRestorations(road, roads, spur), position, L.textField(edit, "original"))
  if matches and not spur and L.kind(roads) == TTABLE:
    L.pushnil()
    while L.next(roads) != 0:
      if L.rawEqual(-1, road) == 0:
        for tile in L.recordedRoad(-1):
          if (tile.x, tile.y, tile.z) == position: matches = false
      L.pop()
  matches

proc luaRoadRestorationMatches(L: PState): cint {.cdecl.} =
  ## Validate the exact original lower slab on this grade or spur.
  L.pushbool(L.roadRestorationMatches(1, 2, 3))
  1

proc resolveRoadFloorEdit(L: PState; road, roads, edit: cint): bool =
  if L.kind(road) != TTABLE or L.kind(edit) != TTABLE: return false
  let kind = roadFloorEditKind(L.textField(edit, "kind"))
  if kind.isNone: return false
  let material = roadFloorEditMaterial(kind.get(), L.optionalTextField(edit, "material"), L.textField(road, "block"))
  let matches = if kind.get() == roadEditLower: L.roadRestorationMatches(road, roads, edit)
    else: L.roadFloorMatches(road, edit, kind.get(), material)
  if matches:
    L.pushstring(material)
    L.setfield(edit, "material")
  matches

proc luaResolveRoadFloorEdit(L: PState): cint {.cdecl.} =
  ## Resolve legacy material fields only for the edit still attached to this recorded road.
  let protected = L.toBool(4)
  let matches = not protected and L.resolveRoadFloorEdit(1, 2, 3)
  L.pushbool(matches)
  if matches: L.pushnil()
  elif protected: L.pushstring("the lower road cell now intersects a building or farm")
  else: L.pushstring("the opening no longer matches the recorded road floor")
  2

proc currentRoadFloorEdit(L: PState; edit: cint): Option[RoadFloorEdit] =
  if L.kind(edit) != TTABLE: return
  let
    kind = roadFloorEditKind(L.textField(edit, "kind"))
    x = L.intField(edit, "x")
    y = L.intField(edit, "y")
    z = L.intField(edit, "z")
  if kind.isNone or x.isNone or y.isNone or z.isNone: return
  let spur = if L.getfield(edit, "spur") == TBOOLEAN: some(L.toBool(-1)) else: none(bool)
  L.pop()
  some(RoadFloorEdit(kind: kind.get(), x: x.get(), y: y.get(), z: z.get(),
    material: L.textField(edit, "material"), original: L.textField(edit, "original"),
    cover: L.optionalTextField(edit, "cover"), slabType: L.optionalTextField(edit, "slabType"), spur: spur))

proc luaRoadFloorRefill(L: PState): cint {.cdecl.} =
  ## Bind the exact excavation to its retained ordinary material supply.
  let edit = L.currentRoadFloorEdit(2)
  if edit.isNone:
    L.pushnil()
    return 1
  let floor = edit.get()
  let opening = roadFloorRefillReceipt(floor)
  if opening.isNone:
    L.pushnil()
    return 1
  let lower = floor.kind == roadEditLower
  let field = if lower: "restorationSupply" else: "slabSupply"
  discard L.getfield(1, field.cstring)
  if lower and not L.toBool(-1):
    L.pop()
    discard L.getfield(1, "slabSupply")
  if L.kind(-1) != TTABLE or L.textField(-1, "item") != floor.material:
    L.pushnil()
    return 1
  L.pushRecord(opening.get())
  L.pushvalue(-2)
  2

proc luaReconcileRoadFloorConflict(L: PState): cint {.cdecl.} =
  ## Use the current saved road and exact observed edit before mutating its conflict.
  const ChangedRoadFloor = "the road floor changed; preserving the new block"
  let
    id = L.textField(1, "id")
    hasRoads = L.kind(2) == TTABLE
    checking = L.toBool(5)
    receipt = roadFloorReceipt(L.toString(4))
  if id == "" or not hasRoads or L.getfield(2, id.cstring) != TTABLE:
    L.pushRecord(floorConflictPending)
    if checking: L.pushstring(ChangedRoadFloor)
    else: L.pushnil()
    return 2
  let road = L.gettop()
  let conflictKind = L.getfield(road, "floorConflict")
  let
    conflict = L.currentRoadFloorEdit(L.gettop())
    observed = L.currentRoadFloorEdit(3)
    sameEdit = observed.isSome and (conflict == observed or
      (not checking and conflictKind == TNIL and receipt == roadFloorChanged and
        L.resolveRoadFloorEdit(road, 2, 3)))
    outcome = roadFloorConflict(receipt, checking, sameEdit)
  case outcome
  of floorConflictPending: discard
  of floorConflictRecorded:
    L.pushvalue(3)
    L.setfield(road, "floorConflict")
    L.pushvalue(3)
    L.setfield(1, "floorConflict")
  of floorConflictCleared:
    L.pushnil()
    L.setfield(road, "floorConflict")
    L.pushnil()
    L.setfield(1, "floorConflict")
  L.pushRecord(outcome)
  if checking and outcome != floorConflictCleared:
    L.pushstring(ChangedRoadFloor)
  else: L.pushnil()
  2

proc luaResolveRoadHalfStep(L: PState): cint {.cdecl.} =
  ## Match this road's exact saved full-step cell before observing the outcome.
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE:
    L.pushbool(false)
    return 1
  let materialKind = L.getfield(2, "material")
  L.pop()
  if materialKind notin [TNIL, TSTRING]:
    L.pushbool(false)
    return 1
  let
    (x, y, z) = (L.intField(2, "x"), L.intField(2, "y"), L.intField(2, "z"))
    material = L.textField(1, "block")
    saved = L.optionalTextField(2, "material")
  if x.isNone or y.isNone or z.isNone:
    L.pushbool(false)
    return 1
  let key = SavedRoadTile(x: x.get(), y: y.get(), z: z.get()).positionKey()
  let recordedStep = L.getfield(1, "steps") == TTABLE and L.boolField(-1, key.cstring)
  let recovery = roadHalfStepRecovery(material, saved, recordedStep)
  if recovery.isSome and saved.isNone:
    L.pushstring(recovery.get())
    L.setfield(2, "material")
  L.pushbool(recovery.isSome)
  1

proc luaRoadRestoreStep(L: PState): cint {.cdecl.} =
  ## Classify current terrain before withdrawing or spending any dirt.
  L.pushRecord(roadRestoreStep(L.toString(1), L.toString(2), L.toBool(3)))
  1

proc observedRoadRestoration(L: PState; cell, observed: cint; spur, protected: bool): RoadRestoreStep =
  ## Classify the actual observed material, leaving an unavailable read unknown.
  let actual = if L.kind(observed) == TTABLE: L.textField(observed, "block") else: ""
  surveyRoadRestoration(L.textField(cell, "block"), actual, spur, protected)

proc appendRoadRestorationCut(L: PState; cuts, cell: cint) =
  ## Queue the exact observed row for the later physical cut pass.
  L.pushvalue(cell)
  L.seti(cuts, L.rawLen(cuts).int + 1)

proc luaSurveyRoadRestoration(L: PState): cint {.cdecl.} =
  ## Add only an observed cut to the same ordered survey and report completion or a blocker.
  let step = L.observedRoadRestoration(2, 3, L.toBool(4), L.toBool(5))
  if step == restoreCut: L.appendRoadRestorationCut(1, 2)
  L.pushbool(step == restoreComplete)
  L.pushRecord(roadRestorationProblem(step))
  2

proc luaObserveRoadRestoration(L: PState): cint {.cdecl.} =
  ## Advance only the inspected cell, retaining a blocker and every earlier cut until survey succeeds.
  let next = L.pushRoadRestorationCell(1, false)
  if next.isNone or L.rawEqual(-1, 2) == 0:
    L.pushbool(false)
    L.pushstring("the lower road cell changed; preserving it")
    return 2
  let step = L.observedRoadRestoration(2, 3, L.boolField(1, "spur"), L.toBool(4))
  let problem = roadRestorationProblem(step)
  if problem.isNone:
    if step == restoreCut:
      discard L.getfield(1, "cuts")
      L.appendRoadRestorationCut(L.gettop(), 2)
    L.pushinteger(next.get())
    L.setfield(1, "surveyed")
  L.pushbool(step == restoreComplete)
  L.pushRecord(problem)
  2

proc luaRoadRestorationMaterials(L: PState): cint {.cdecl.} =
  ## Quote the exact ordinary material needed by the observed cut list.
  L.pushRecord(roadRestorationMaterials(L.rawLen(1).int))
  1

proc luaRoadGradeFloor(L: PState): cint {.cdecl.} =
  ## Select the grade from the exact saved endpoints and existing completion marker.
  let source = L.roadPointField(1, "source")
  let target = L.roadPointField(1, "target")
  let sourceY = if source.isSome: some(source.get().y) else: none(int)
  let targetY = if target.isSome: some(target.get().y) else: none(int)
  L.pushRecord(roadGradeFloor(L.textField(1, "block"), sourceY, targetY, L.boolField(1, "levelled")))
  1

proc luaStageRoadGrade(L: PState): cint {.cdecl.} =
  ## Apply the previous bundle's checked plan during native-first reload.
  discard L.getfield(1, "grade")
  let alreadyRecorded = L.toBool(-1)
  L.pop()
  if not alreadyRecorded:
    let grade = planRoadGrade(L.recordedRoad(1), L.roadKeySet(2), L.toInt(3).int)
    L.pushRecord(grade)
    L.setfield(1, "grade")
  L.pushbool(not alreadyRecorded)
  1

proc luaStageRoadSpur(L: PState): cint {.cdecl.} =
  ## Keep the previous route's retirement ledger for as long as its cleanup remains active.
  discard L.getfield(1, "previousRoute")
  let active = L.toBool(-1) and not L.boolField(1, "spurRetired")
  if active:
    discard L.getfield(1, "retired")
    if not L.toBool(-1):
      L.createtable(0, 0)
      L.setfield(1, "retired")
  L.pushbool(active)
  1

proc luaRoadGradeNeighbor(L: PState): cint {.cdecl.} =
  ## Decode one other lane at a time so the actor keeps its original per-road yields.
  let owner = L.textField(1, "id")
  if owner == L.toString(2):
    L.pushnil()
    return 1
  try:
    L.pushRecord(L.recordedRoad(1))
  except ValueError as failure:
    L.pushnil()
    L.pushstring(failure.msg)
    return 2
  L.pushstring(owner)
  2

proc luaRoadGradeObservation(L: PState): cint {.cdecl.} =
  ## Give the actor an exact retained step to inspect only when that shared cell can be verified.
  if not L.boolField(1, "canObserve") or L.getfield(1, "cell") != TTABLE:
    L.pushnil()
    return 1
  let cell = L.roadPosition(L.gettop())
  let actor = Feet(x: L.numberField(2, "x"), y: L.numberField(2, "y"), z: L.numberField(2, "z"))
  L.pushRecord(BlockPosition(x: cell.x, y: cell.y, z: cell.z))
  L.pushbool(needsRoadStepApproach(cell, actor))
  2

proc registerRoadRestoration*(L: PState) =
  ## Bind the same saved floor and grade operations used by the road executor.
  L.register("nativeRoadRecessibleGround", luaRoadRecessibleGround)
  L.register("nativeRoadRecession", luaRoadRecession)
  L.register("nativeRoadRefillAdmission", luaRoadRefillAdmission)
  L.register("nativeRoadFloorMatches", luaRoadFloorMatches)
  L.register("nativeRoadRestorations", luaRoadRestorations)
  L.register("nativeBeginRoadRestoration", luaBeginRoadRestoration)
  L.register("nativeNextRoadRestorationCell", luaNextRoadRestorationCell)
  L.register("nativeObserveRoadRestoration", luaObserveRoadRestoration)
  L.register("nativeRoadRestorationDemand", luaRoadRestorationDemand)
  L.register("nativeAdvanceRoadRestorationCut", luaAdvanceRoadRestorationCut)
  L.register("nativeRecordRestoredRoadCell", luaRecordRestoredRoadCell)
  L.register("nativeFinishRoadRestorations", luaFinishRoadRestorations)
  L.register("nativeRoadRestorationMatches", luaRoadRestorationMatches)
  L.register("nativeResolveRoadFloorEdit", luaResolveRoadFloorEdit)
  L.register("nativeRoadFloorRefill", luaRoadFloorRefill)
  L.register("nativeReconcileRoadFloorConflict", luaReconcileRoadFloorConflict)
  L.register("nativeResolveRoadHalfStep", luaResolveRoadHalfStep)
  L.register("nativeRoadRestoreStep", luaRoadRestoreStep)
  L.register("nativeSurveyRoadRestoration", luaSurveyRoadRestoration)
  L.register("nativeRoadRestorationMaterials", luaRoadRestorationMaterials)
  L.register("nativeRoadGradeFloor", luaRoadGradeFloor)
  L.register("nativeStageRoadGrade", luaStageRoadGrade)
  L.register("nativeStageRoadSpur", luaStageRoadSpur)
  L.register("nativeRoadGradeNeighbor", luaRoadGradeNeighbor)
  L.register("nativeRoadGradeObservation", luaRoadGradeObservation)
