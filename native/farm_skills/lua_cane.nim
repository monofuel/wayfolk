## Bind cane placement planning to observed Minecraft facts.

import
  std/options,
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../terrain_skills/lua_box,
  ./cane

proc caneCell(L: PState, ptrIndex: cint): CaneCell =
  CaneCell(x: L.intField(ptrIndex, "x").get(), y: L.intField(ptrIndex, "y").get(),
    z: L.intField(ptrIndex, "z").get())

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
  var protected: seq[CaneCell]
  var index = 1
  while L.geti(4, index) == TTABLE:
    protected.add L.caneCell(L.absIndex(-1))
    L.pop()
    inc index
  L.pop()
  L.pushRecord(caneStands(L.readSparseCells(1), L.caneCell(2), actor, protected))
  1

proc luaCaneProgress(L: PState): cint {.cdecl.} =
  L.pushRecord(caneProgress(L.toString(2), L.toBool(3), L.boolField(1, "planted"),
    L.intField(1, "before").get(-1), L.toInt(4).int))
  1

proc registerCane*(L: PState) =
  L.register("nativeCaneNeighbors", luaCaneNeighbors)
  L.register("nativeCaneSites", luaCaneSites)
  L.register("nativeCaneStands", luaCaneStands)
  L.register("nativeCaneProgress", luaCaneProgress)
