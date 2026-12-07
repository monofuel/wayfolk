## Bind cane placement planning to observed Minecraft facts.

import
  std/[options, sets],
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../terrain_skills/lua_box,
  ../structure_skills/[building, lua_plan],
  ./cane

proc caneCell(L: PState, ptrIndex: cint): CaneCell =
  CaneCell(x: L.intField(ptrIndex, "x").get(), y: L.intField(ptrIndex, "y").get(),
    z: L.intField(ptrIndex, "z").get())

proc caneCells(L: PState, arg: cint): seq[CaneCell] =
  var index = 1
  while L.geti(arg, index) == TTABLE:
    result.add L.caneCell(L.absIndex(-1))
    L.pop()
    inc index
  L.pop()

proc luaCaneShorePage(L: PState): cint {.cdecl.} =
  ## Decode this page and retain its actual visited coordinates for the next one.
  let cells = L.caneCells(1)
  var seen: HashSet[CaneCell]
  for cell in cells:
    if L.boolField(2, cell.caneShoreKey().cstring): seen.incl cell
  let page = caneShorePage(cells, seen, not L.provenFalse(1, "complete"), L.boolField(1, "truncated"))
  for cell in seen:
    L.pushbool(true)
    L.setfield(2, cell.caneShoreKey().cstring)
  L.pushRecord(page)
  1

proc luaCaneShoreProbes(L: PState): cint {.cdecl.} =
  ## Supply the game's existing loaded water and ice observation requests.
  L.pushRecord(caneShoreProbes())
  1

proc luaCaneShoreBlocker(L: PState): cint {.cdecl.} =
  ## Explain an unfinished discovery without an unsupported absence claim.
  L.pushstring(caneShoreBlocker(L.toBool(1), L.toBool(2)))
  1

proc caneRootObservations(L: PState, arg: cint): seq[CaneObservation] =
  var index = 1
  while L.geti(arg, index) == TTABLE:
    let row = L.absIndex(-1)
    result.add CaneObservation(cell: L.caneCell(row), supported: L.boolField(row, "supported"),
      protected: L.boolField(row, "protected"))
    L.pop()
    inc index
  L.pop()

proc luaAddCaneShore(L: PState): cint {.cdecl.} =
  var plan = CanePlantPlan(state: "planned", exactRoots: true)
  if L.kind(1) == TTABLE:
    if L.getfield(1, "water") == TTABLE: plan.water = some(L.caneCell(-1))
    L.pop()
    if L.getfield(1, "cells") == TTABLE: plan.cells = L.caneCells(L.absIndex(-1))
    L.pop()
  let enough = plan.addCaneShore(L.caneCell(2), L.caneRootObservations(3), L.toInt(4, 1).int)
  L.pushRecord(plan)
  L.pushbool(enough)
  2

proc luaCanePlannedCount(L: PState): cint {.cdecl.} =
  let cells = if L.getfield(1, "cells") == TTABLE: L.rawLen(-1).int else: 0
  L.pop()
  let requested = if L.kind(2) == TNUMBER: some(L.toInt(2).int) else: none(int)
  L.pushRecord(canePlannedCount(cells, requested))
  1

proc luaCaneObservationNear(L: PState): cint {.cdecl.} =
  let actor = Feet(x: L.numberField(2, "x"), y: L.numberField(2, "y"), z: L.numberField(2, "z"))
  L.pushbool(caneObservationNear(L.caneCell(1), actor, L.toNumber(3)))
  1

proc luaCaneNeighbors(L: PState): cint {.cdecl.} =
  let neighbors = L.caneCell(1).caneNeighbors()
  L.pushRecord(@neighbors)
  1

proc luaCaneStands(L: PState): cint {.cdecl.} =
  let actor = Feet(x: L.numberField(3, "x"), y: L.numberField(3, "y"), z: L.numberField(3, "z"))
  L.pushRecord(caneStands(L.readSparseCells(1), L.caneCell(2), actor, L.caneCells(4)))
  1

proc luaCaneHarvestStands(L: PState): cint {.cdecl.} =
  ## Use the known farm and rooted cane footprints while planning the approach.
  let actor = Feet(x: L.numberField(3, "x"), y: L.numberField(3, "y"), z: L.numberField(3, "z"))
  var
    plots: seq[Footprint]
    index = 1
  while L.geti(5, index) == TTABLE:
    plots.add L.footprint(-1)
    L.pop()
    inc index
  L.pop()
  L.pushRecord(caneHarvestStands(L.readSparseCells(1), L.caneCell(2), actor, L.caneCells(4), plots))
  1

proc luaCaneHarvestSurvey(L: PState): cint {.cdecl.} =
  ## Read the root and each observed upper block from the existing game queries.
  var
    columns: seq[CaneColumnRead]
    index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    var column = CaneColumnRead(root: L.caneCell(row))
    for height in 0 .. column.blocks.high:
      if L.geti(row, height + 1) == TSTRING:
        column.blocks[height] = L.toString(-1)
      L.pop()
    columns.add column
    L.pop()
    inc index
  L.pop()
  L.pushRecord(caneHarvestSurvey(columns))
  1

proc luaCaneProgress(L: PState): cint {.cdecl.} =
  L.pushRecord(caneProgress(L.toString(2), L.toBool(3), L.boolField(1, "planted"),
    L.intField(1, "before").get(-1), L.toInt(4).int))
  1

proc luaCaneRootBlocker(L: PState): cint {.cdecl.} =
  ## Connect the guard to the live block and crop-survival facts.
  let issue = if L.kind(1) == TTABLE:
      caneRootBlocker(L.textField(1, "block"), L.boolField(1, "caneRootSupported"), L.toBool(2))
    else: caneRootBlocker("", false, false)
  if issue != "": L.pushstring(issue)
  else: L.pushnil()
  1

proc luaCaneSupplyBlocker(L: PState): cint {.cdecl.} =
  let ordinary = if L.kind(1) == TNUMBER: some(L.toInt(1).int) else: none(int)
  let issue = caneSupplyBlocker(ordinary, L.toInt(2).int, L.toInt(3).int, L.toInt(4).int)
  if issue != "": L.pushstring(issue)
  else: L.pushnil()
  1

proc luaCaneSupplyRead(L: PState): cint {.cdecl.} =
  var observations: seq[CaneRootRead]
  var index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    observations.add CaneRootRead(observed: L.textField(row, "observed"),
      planted: L.boolField(row, "planted"), before: L.intField(row, "before").get(-1))
    L.pop()
    inc index
  L.pop()
  L.pushRecord(caneSupplyRead(observations, L.toBool(2), L.toInt(3).int))
  1

proc luaCanePlantingCount(L: PState): cint {.cdecl.} =
  let requested = if L.kind(1) == TNUMBER: some(L.toInt(1).int) else: none(int)
  L.pushRecord(canePlantingCount(requested, L.toInt(2).int, L.toInt(3).int))
  1

proc luaCaneBalance(L: PState): cint {.cdecl.} =
  ## Read original and current harvest receipts through the same typed count.
  let harvest = CaneYield(beforeHave: L.intField(1, "beforeHave").get(-1),
    expected: L.intField(1, "expected").get(-1), stored: L.intField(1, "stored").get(-1),
    unrecovered: L.intField(1, "unrecovered").get(0), ordinaryFloor: L.intField(1, "ordinaryFloor"))
  L.pushRecord(caneBalance(harvest, L.toInt(2).int, L.toInt(3).int))
  1

proc registerCane*(L: PState) =
  L.register("nativeCaneShorePage", luaCaneShorePage)
  L.register("nativeCaneShoreProbes", luaCaneShoreProbes)
  L.register("nativeCaneShoreBlocker", luaCaneShoreBlocker)
  L.register("nativeCaneNeighbors", luaCaneNeighbors)
  L.register("nativeAddCaneShore", luaAddCaneShore)
  L.register("nativeCanePlannedCount", luaCanePlannedCount)
  L.register("nativeCaneObservationNear", luaCaneObservationNear)
  L.register("nativeCaneStands", luaCaneStands)
  L.register("nativeCaneHarvestStands", luaCaneHarvestStands)
  L.register("nativeCaneHarvestSurvey", luaCaneHarvestSurvey)
  L.register("nativeCaneProgress", luaCaneProgress)
  L.register("nativeCaneRootBlocker", luaCaneRootBlocker)
  L.register("nativeCaneSupplyBlocker", luaCaneSupplyBlocker)
  L.register("nativeCaneSupplyRead", luaCaneSupplyRead)
  L.register("nativeCanePlantingCount", luaCanePlantingCount)
  L.register("nativeCaneBalance", luaCaneBalance)
