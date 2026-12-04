## Present typed house plans and observed shell geometry to the placement adapter.

import
  std/[options, sets, tables],
  ../[lua53, lua_fields, terrain_skills],
  ../terrain_skills/lua_box,
  ../navigation/passage_search,
  ./[blueprint, building]

proc footprint(L: PState, index: cint): Footprint =
  ## Decode the four world-coordinate edges used by the existing site records.
  Footprint(x0: L.intField(index, "x0").get(), x1: L.intField(index, "x1").get(),
    z0: L.intField(index, "z0").get(), z1: L.intField(index, "z1").get())

proc plan(L: PState, index: cint): BuildingPlan =
  ## Keep stored plans compatible with existing saves and callers.
  Footprint(result) = L.footprint(index)
  result.floorY = L.intField(index, "floorY").get()
  result.height = L.intField(index, "height").get()
  result.doorX = L.intField(index, "doorX").get()
  result.doorZ = L.intField(index, "doorZ").get()
  result.door = L.textField(index, "door")
  result.planks = L.textField(index, "planks")
  result.log = L.textField(index, "log")
  result.material = L.optionalTextField(index, "material")

proc luaHousePlan(L: PState): cint {.cdecl.} =
  ## Create the same footprint and centered opening from actual block coordinates.
  let area = Footprint(x0: L.toInt(1).int, z0: L.toInt(2).int, x1: L.toInt(3).int, z1: L.toInt(4).int)
  let side = if L.gettop() < 7 or L.kind(7) == TNIL: "west" else: L.toString(7)
  L.pushRecord(housePlan(area, L.toInt(5).int, L.toString(6), side))
  1

proc luaInside(L: PState): cint {.cdecl.} =
  ## Classify a cell against its exact building footprint.
  L.pushbool(L.footprint(1).inside(L.toInt(2).int, L.toInt(3).int))
  1

proc luaDoorInward(L: PState): cint {.cdecl.} =
  ## Supply the approach vector to the actor's walker.
  let offset = L.plan(1).doorInward
  L.pushinteger(offset.x)
  L.pushinteger(offset.z)
  2

proc luaOverlaps(L: PState): cint {.cdecl.} =
  ## Compare two retained structures using the original requested margin.
  proc bounds(index: cint): HorizontalBounds =
    ## Preserve fractional protection queries independently of integer building plans.
    HorizontalBounds(x0: L.numberField(index, "x0"), x1: L.numberField(index, "x1"),
      z0: L.numberField(index, "z0"), z1: L.numberField(index, "z1"))
  L.pushbool(overlaps(bounds(1), bounds(2), L.toNumber(3)))
  1

proc luaShellCells(L: PState): cint {.cdecl.} =
  ## Present the complete typed placement order.
  L.pushRecord(L.plan(1).shellCells)
  1

proc luaShellStands(L: PState): cint {.cdecl.} =
  ## Select candidate stances from the caller's actual site scan.
  L.pushRecord(shellStands(ObservedBox(blocks: L.readSparseCells(2)), L.plan(1)))
  1

proc luaMissingShellBlocks(L: PState): cint {.cdecl.} =
  ## Count the real unfilled blocks of the chosen shell.
  L.pushinteger(missingShellBlocks(ObservedBox(blocks: L.readSparseCells(2)), L.plan(1)))
  1

proc luaNaturalFloor(L: PState): cint {.cdecl.} =
  ## Apply the same floor rule to planning and completion.
  L.pushbool(naturalFloor(L.toString(1)))
  1

proc luaShellComplete(L: PState): cint {.cdecl.} =
  ## Read back the original shell and both door halves after physical actions.
  L.pushbool(shellComplete(ObservedBox(blocks: L.readSparseCells(2)), L.plan(1)))
  1

proc cells(L: PState, index: cint): seq[TerrainCell] =
  ## Preserve the placement target order and original positions.
  var row = 1
  while L.geti(index, row) == TTABLE:
    result.add (L.intField(-1, "x").get(), L.intField(-1, "y").get(), L.intField(-1, "z").get())
    L.pop()
    inc row
  L.pop()

proc declined(L: PState, index: cint): HashSet[string] =
  ## Read the actual failed observations for this build pass.
  L.pushnil()
  while L.next(index) != 0:
    if L.toBool(-1): result.incl L.toString(-2)
    L.pop()

proc luaPendingLayer(L: PState): cint {.cdecl.} =
  ## Return the exact remaining count and the original indices at the lowest layer.
  L.pushRecord(pendingLayer(L.readSparseCells(1), L.cells(2)))
  1

proc luaBuildingFloorPath(L: PState): cint {.cdecl.} =
  ## Use only filled supports and observed headroom in the current building scan.
  let blocks = L.readSparseCells(1)
  let start = FloorStep(x: L.toInt(2).int, z: L.toInt(3).int)
  let target = FloorStep(x: L.toInt(4).int, z: L.toInt(5).int)
  let floorY = L.toInt(6).int
  let path = shortestFloorPath(start, target, proc(step: FloorStep): bool =
    blocks.blueprintSolid((step.x, floorY, step.z)) and
      blocks.getOrDefault((step.x, floorY + 1, step.z), "air").passableBody and
      blocks.getOrDefault((step.x, floorY + 2, step.z), "air").passableBody)
  if path.isSome: L.pushRecord(path.get())
  else: L.pushnil()
  1

proc luaBestShellStand(L: PState): cint {.cdecl.} =
  ## Compare a group of candidate stances without a Lua crossing for each placement ray.
  let
    blocks = L.readSparseCells(1)
    layer = L.cells(2)
    failed = L.declined(4)
    unreachable = L.declined(5)
    floorY = L.intField(6, "floorY").get()
    scaffolds = L.intField(6, "scaffolds").get()
    current = L.intField(6, "current").get(0)
    reach = L.numberField(6, "reach")
    eye = L.numberField(6, "eye")
  var bestIndex, bestScore: int
  for index in L.toInt(7).int..L.toInt(8).int:
    if index == current: continue
    if L.geti(3, index) != TTABLE:
      L.pop()
      break
    let stand = BuildingStand(x: L.intField(-1, "x").get(), z: L.intField(-1, "z").get(),
      h: L.intField(-1, "h").get())
    L.pop()
    if stand.standKey in unreachable: continue
    let score = standScore(blocks, stand, floorY, layer, failed, scaffolds, reach, eye)
    if score > bestScore:
      bestIndex = index
      bestScore = score
  L.pushinteger(bestIndex)
  L.pushinteger(bestScore)
  2

proc registerBuilding*(L: PState) =
  ## Expose building geometry without moving or placing from the native planner.
  L.register("nativeHousePlan", luaHousePlan)
  L.register("nativeHouseInside", luaInside)
  L.register("nativeHouseDoorInward", luaDoorInward)
  L.register("nativeBuildingOverlap", luaOverlaps)
  L.register("nativeHouseCells", luaShellCells)
  L.register("nativeHouseSpots", luaShellStands)
  L.register("nativeMissingShellBlocks", luaMissingShellBlocks)
  L.register("nativeNaturalBuildingFloor", luaNaturalFloor)
  L.register("nativeHouseComplete", luaShellComplete)
  L.register("nativePendingBuildingLayer", luaPendingLayer)
  L.register("nativeBuildingFloorPath", luaBuildingFloorPath)
  L.register("nativeBestShellStand", luaBestShellStand)
