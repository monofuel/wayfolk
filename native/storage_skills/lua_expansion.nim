## Present observed blocks and existing building plans to the expansion geometry.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ../structure_skills/building,
  ../terrain_skills/lua_box,
  ./[chest_places, expansion]

proc cell(L: PState, index: cint): ChestCell =
  ## Read an exact block coordinate from the placement adapter.
  ChestCell(x: L.intField(index, "x").get(), y: L.intField(index, "y").get(),
    z: L.intField(index, "z").get())

proc room(L: PState): ExpansionRoom =
  ## Decode a room and its protected furniture from the observed scan.
  let plan = BuildingPlan(x0: L.intField(2, "x0").get(), x1: L.intField(2, "x1").get(),
    z0: L.intField(2, "z0").get(), z1: L.intField(2, "z1").get(),
    floorY: L.intField(2, "floorY").get(), doorX: L.intField(2, "doorX").get(),
    doorZ: L.intField(2, "doorZ").get())
  ExpansionRoom(plan: plan, blocks: L.readSparseCells(1), furniture: L.readSparseCells(3))

proc luaExpansionSites(L: PState): cint {.cdecl.} =
  ## Rank the eligible lower and upper storage cells.
  var
    cells: seq[ChestCell]
    row = 1
  while L.geti(4, row) == TTABLE:
    cells.add L.cell(-1)
    L.pop()
    inc row
  L.pop()
  let feet = Feet(x: L.numberField(5, "x"), y: L.numberField(5, "y"), z: L.numberField(5, "z"))
  L.pushRecord(L.room().expansionSites(cells, feet))
  1

proc luaExpansionStance(L: PState): cint {.cdecl.} =
  ## Recheck a saved chest placement without moving or spending anything.
  var prefer = none(ChestCell)
  if L.kind(6) == TTABLE: prefer = some(L.cell(6))
  let target = L.cell(4)
  let checked = L.room().expansionStance(target, L.toString(5), prefer, L.toInt(7).int)
  L.pushRecord(checked.stand)
  L.pushRecord(checked.reason)
  2

proc registerChestExpansion*(L: PState) =
  ## Share the same observed storage geometry between planning and rechecking.
  L.register("nativeStorageExpansionSites", luaExpansionSites)
  L.register("nativeStorageExpansionStance", luaExpansionStance)
