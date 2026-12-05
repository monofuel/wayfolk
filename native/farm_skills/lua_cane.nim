## Bind cane placement planning to observed Minecraft facts.

import
  std/options,
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../terrain_skills/lua_box,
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

proc luaCaneShores(L: PState): cint {.cdecl.} =
  L.pushRecord(caneShores(L.caneCells(1), L.caneCells(2)))
  1

proc luaCaneSites(L: PState): cint {.cdecl.} =
  var observations: seq[CaneObservation]
  var index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    observations.add CaneObservation(cell: L.caneCell(row), supported: L.boolField(row, "supported"),
      protected: L.boolField(row, "protected"))
    L.pop()
    inc index
  L.pop()
  L.pushRecord(availableCaneSites(observations))
  1

proc luaCaneNeighbors(L: PState): cint {.cdecl.} =
  let neighbors = L.caneCell(1).caneNeighbors()
  L.pushRecord(@neighbors)
  1

proc luaCaneStands(L: PState): cint {.cdecl.} =
  let actor = Feet(x: L.numberField(3, "x"), y: L.numberField(3, "y"), z: L.numberField(3, "z"))
  L.pushRecord(caneStands(L.readSparseCells(1), L.caneCell(2), actor, L.caneCells(4)))
  1

proc luaCaneProgress(L: PState): cint {.cdecl.} =
  L.pushRecord(caneProgress(L.toString(2), L.toBool(3), L.boolField(1, "planted"),
    L.intField(1, "before").get(-1), L.toInt(4).int))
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
  L.register("nativeCaneShores", luaCaneShores)
  L.register("nativeCaneNeighbors", luaCaneNeighbors)
  L.register("nativeCaneSites", luaCaneSites)
  L.register("nativeCaneStands", luaCaneStands)
  L.register("nativeCaneProgress", luaCaneProgress)
  L.register("nativeCaneSupplyRead", luaCaneSupplyRead)
  L.register("nativeCanePlantingCount", luaCanePlantingCount)
  L.register("nativeCaneBalance", luaCaneBalance)
