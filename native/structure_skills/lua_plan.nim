## Decode and advance the retained building plan for construction adapters.

import
  std/options,
  ../[lua53, lua_fields],
  ../terrain_skills/lua_box,
  ../terrain_skills,
  ./[blueprint, building]

proc footprint*(L: PState, index: cint): Footprint =
  ## Read the four world-coordinate edges of an existing site.
  Footprint(x0: L.intField(index, "x0").get(), x1: L.intField(index, "x1").get(),
    z0: L.intField(index, "z0").get(), z1: L.intField(index, "z1").get())

proc anchorCoordinate(L: PState, index: cint, name: cstring): Option[float] =
  if L.getfield(index, name) == TNUMBER: result = some(L.coordinateNumber(-1))
  L.pop()

proc readAnchor*(L: PState, index: cint): Option[TerrainCell] =
  ## Decode the accepted player's fractional position using the same block and floor rules.
  if L.kind(index) != TTABLE: return
  let (x, y, z) = (L.anchorCoordinate(index, "x"), L.anchorCoordinate(index, "y"), L.anchorCoordinate(index, "z"))
  if x.isSome and y.isSome and z.isSome:
    result = some(buildingAnchor(Feet(x: x.get(), y: y.get(), z: z.get())))

proc plan*(L: PState, index: cint): BuildingPlan =
  ## Keep observed and saved building plans on the same representation.
  Footprint(result) = L.footprint(index)
  result.floorY = L.intField(index, "floorY").get()
  result.height = L.intField(index, "height").get()
  result.doorX = L.intField(index, "doorX").get()
  result.doorZ = L.intField(index, "doorZ").get()
  result.door = L.textField(index, "door")
  result.planks = L.textField(index, "planks")
  result.log = L.textField(index, "log")
  result.material = L.optionalTextField(index, "material")

proc luaBuildingShellMode(L: PState): cint {.cdecl.} =
  L.pushRecord(L.textField(1, "state").buildingShellMode)
  1

proc luaStageBuildingShell(L: PState): cint {.cdecl.} =
  ## Keep the original stable building record through interruption.
  let job = stageBuildingShell(L.textField(1, "id"), L.textField(1, "state"))
  if job.isSome:
    L.pushstring("building")
    L.setfield(1, "state")
  L.pushRecord(job)
  1

proc luaShellDoorSupply(L: PState): cint {.cdecl.} =
  discard L.getfield(1, "doorSupply")
  let supply = L.toBool(-1)
  L.pop()
  L.pushbool(buildingShellDoorSupply(L.toString(2), supply))
  1

proc luaFinishBuildingShell(L: PState): cint {.cdecl.} =
  ## Write the retained shell outcome only with a genuine completed observation.
  if L.kind(2) != TTABLE or L.getfield(1, "plan") != TTABLE:
    L.pushnil()
    return 1
  let planned = L.plan(-1)
  L.pop()
  let checkpoint = finishBuildingShell(L.textField(1, "id"), L.textField(1, "state"), planned,
    ObservedBox(blocks: L.readSparseCells(2)))
  if checkpoint.isSome:
    L.pushstring("shell")
    L.setfield(1, "state")
    for key in ["shellSupply", "doorSupply", "logSupply", "joineryLogSupply", "joinerySupply"]:
      L.pushnil()
      L.setfield(1, key.cstring)
  L.pushRecord(checkpoint)
  1

proc luaShellMaterialWork(L: PState): cint {.cdecl.} =
  L.pushRecord(shellMaterialWork(ObservedBox(blocks: L.readSparseCells(2)), L.plan(1)))
  1

proc luaShellJoineryWork(L: PState): cint {.cdecl.} =
  let work = ShellMaterialWork(shell: L.textField(1, "shell"), planks: L.textField(1, "planks"),
    needed: L.intField(1, "needed").get(0))
  L.pushRecord(shellJoineryWork(work, L.toInt(2).int, L.toInt(3).int))
  1

proc luaBlueprintProgress(L: PState): cint {.cdecl.} =
  L.pushRecord(BlueprintProgress())
  1

proc luaBlueprintPlacement(L: PState): cint {.cdecl.} =
  ## A confirmed placement invalidates the earlier placement refusals.
  if L.toBool(3):
    L.createtable(0, 0)
    L.setfield(1, "failed")
  elif L.getfield(1, "failed") == TTABLE:
    let key = L.textField(2, "key")
    if key != "":
      L.pushbool(true)
      L.setfield(-2, key.cstring)
  0

proc luaBlueprintRefresh(L: PState): cint {.cdecl.} =
  ## Preserve failures across a repeated observation of the same geometry.
  if not sameBlueprintGeometry(L.readSparseCells(2), L.readSparseCells(3)):
    for field in ["failed", "unreachable"]:
      L.createtable(0, 0)
      L.setfield(1, field.cstring)
  0

proc luaBlueprintStand(L: PState): cint {.cdecl.} =
  ## Bind the actor's real path and pillar outcomes to the exact selected stand.
  let stand = BuildingStand(x: L.intField(2, "x").get(), z: L.intField(2, "z").get(),
    h: L.intField(2, "h").get())
  let outcome = blueprintStandOutcome(stand, L.toInt(3).int, L.toBool(4), L.toBool(5))
  if outcome.active.isSome:
    L.pushRecord(outcome.active)
    L.setfield(1, "active")
    L.pushRecord(outcome.stance)
    L.setfield(1, "stance")
  if outcome.unreachable.isSome and L.getfield(1, "unreachable") == TTABLE:
    L.pushbool(true)
    L.setfield(-2, outcome.unreachable.get().cstring)
  0

proc registerBuildingShell*(L: PState) =
  L.register("nativeBuildingShellMode", luaBuildingShellMode)
  L.register("nativeStageBuildingShell", luaStageBuildingShell)
  L.register("nativeShellDoorSupply", luaShellDoorSupply)
  L.register("nativeFinishBuildingShell", luaFinishBuildingShell)
  L.register("nativeShellMaterialWork", luaShellMaterialWork)
  L.register("nativeShellJoineryWork", luaShellJoineryWork)
  L.register("nativeBlueprintProgress", luaBlueprintProgress)
  L.register("nativeBlueprintPlacement", luaBlueprintPlacement)
  L.register("nativeBlueprintRefresh", luaBlueprintRefresh)
  L.register("nativeBlueprintStand", luaBlueprintStand)
