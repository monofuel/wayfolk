## Carry observed mine access between jobs in the companion's existing world memory.

import
  std/[json, math, options, strutils, tables],
  ../bot/[build_plots, mine_routes, types, underground_escape],
  ./[actors, memory_store]

const BuildingDepth = 10

proc jsonInt(v: JsonNode, res: var int): bool =
  ## Accept both JInt and whole-number JFloat (from Lua 5.3 memory.set tables).
  if v.isNil: return false
  if v.kind == JInt:
    res = v.getInt()
    return true
  if v.kind == JFloat:
    let f = v.getFloat()
    if f == float64(int(f)):
      res = int(f)
      return true
  false

proc observedHull*(folk: Folk): Option[BaseHull] =
  ## Read the last protected surface extent without assuming unloaded land is empty.
  if folk.memory.isNil: return
  let h = folk.memory{"basePlan","hull"}
  if h.isNil or h.kind != JArray or h.len != 4: return
  var vals: array[4, int]
  for i in 0..3:
    if not jsonInt(h[i], vals[i]): return
  some(BaseHull(minX: vals[0], minZ: vals[1], maxX: vals[2], maxZ: vals[3]))

proc observedExactHull*(folk: Folk): Option[BaseHull] =
  ## Read the unpadded physical settlement extent (never the +BuildingDepth mine excavation buffer).
  if folk.memory.isNil: return
  let dh = folk.memory{"basePlan","doorHull"}
  if not dh.isNil and dh.kind == JArray and dh.len == 4:
    var vals: array[4, int]
    var ok = true
    for i in 0..3:
      if not jsonInt(dh[i], vals[i]): ok = false
    if ok:
      return some(BaseHull(minX: vals[0], minZ: vals[1], maxX: vals[2], maxZ: vals[3]))
  let padded = folk.observedHull
  if padded.isNone: return
  let h = padded.get()
  let exact = BaseHull(
    minX: h.minX + BuildingDepth,
    minZ: h.minZ + BuildingDepth,
    maxX: h.maxX - BuildingDepth,
    maxZ: h.maxZ - BuildingDepth
  )
  if exact.minX >= exact.maxX or exact.minZ >= exact.maxZ: return
  some(exact)

proc includeDoors*(folk: Folk, rows: JsonNode) =
  ## Extend the settlement envelope around real entrances and their building depth.
  ## An incomplete page can add protection but never erases a known outlying site.
  let home = folk.memory{"idle","home"}
  if home.isNil or home.kind != JObject or rows.isNil or rows.kind != JArray: return
  for key in ["x","y","z"]:
    if home{key}.isNil or home[key].kind != JInt: return
  let
    x = home["x"].getInt
    z = home["z"].getInt
  var bounds = folk.observedHull.get(BaseHull(minX:x,maxX:x,minZ:z,maxZ:z))
  var exact = folk.observedExactHull.get(BaseHull(minX:x,maxX:x,minZ:z,maxZ:z))
  for p in rows:
    for key in ["x","y","z"]:
      if p{key}.isNil or p[key].kind != JInt: return
    let
      dx = p["x"].getInt
      dz = p["z"].getInt
    if abs(p["y"].getInt-home["y"].getInt)>16 or max(abs(dx-x),abs(dz-z))>112: continue
    bounds.minX = min(bounds.minX,dx-BuildingDepth)
    bounds.maxX = max(bounds.maxX,dx+BuildingDepth)
    bounds.minZ = min(bounds.minZ,dz-BuildingDepth)
    bounds.maxZ = max(bounds.maxZ,dz+BuildingDepth)
    exact.minX = min(exact.minX,dx)
    exact.maxX = max(exact.maxX,dx)
    exact.minZ = min(exact.minZ,dz)
    exact.maxZ = max(exact.maxZ,dz)
  if bounds.minX == bounds.maxX or
      (some(bounds) == folk.observedHull and some(exact) == folk.observedExactHull and
       not folk.memory{"basePlan","doorHull"}.isNil): return
  let candidate = folk.memory.copy()
  if not candidate.hasKey("basePlan"): candidate["basePlan"] = newJObject()
  if candidate["basePlan"].kind != JObject: return
  candidate["basePlan"]["hull"] = %*[bounds.minX,bounds.minZ,bounds.maxX,bounds.maxZ]
  if exact.minX < exact.maxX and exact.minZ < exact.maxZ:
    candidate["basePlan"]["doorHull"] = %*[exact.minX,exact.minZ,exact.maxX,exact.maxZ]
  if ($candidate).len > MaxMemoryBytes: return
  folk.memory = candidate
  folk.memoryDirty = true

proc observedFarmBed*(folk: Folk): Option[BlockPos] =
  ## Read the last verified 9x9 farm bed center so live inspect_farm survives player presence and restarts.
  if folk.memory.isNil: return
  let b = folk.memory{"basePlan", "farmBed"}
  if b.isNil or b.kind != JArray or b.len != 3: return
  for v in b:
    if v.kind != JInt: return
  some((b[0].getInt, b[1].getInt, b[2].getInt))

proc saveFarmBed*(folk: Folk, center: BlockPos) =
  ## Persist the verified 9x9 farm center without storing stale plant states.
  if folk.memory.isNil or folk.memory.kind != JObject: return
  if some(center) == folk.observedFarmBed(): return
  let candidate = folk.memory.copy()
  if not candidate.hasKey("basePlan"): candidate["basePlan"] = newJObject()
  if candidate["basePlan"].kind != JObject: return
  candidate["basePlan"]["farmBed"] = %*[center.x, center.y, center.z]
  if ($candidate).len > MaxMemoryBytes: return
  folk.memory = candidate
  folk.memoryDirty = true

proc observedBuildings*(folk: Folk): seq[BlockPos] =
  ## Read recorded building footprint coordinates from shared basePlan (#91).
  if folk.memory.isNil: return
  let rows = folk.memory{"basePlan", "buildings"}
  if rows.isNil or rows.kind != JArray: return
  for entry in rows:
    if entry.kind != JObject: continue
    let x = entry{"x"}.getInt(low(int))
    let y = entry{"y"}.getInt(low(int))
    let z = entry{"z"}.getInt(low(int))
    if x == low(int) or y == low(int) or z == low(int): continue
    let w = max(1, entry{"w"}.getInt(1))
    let d = max(1, entry{"d"}.getInt(1))
    result.add (x, y, z)
    result.add (x + w - 1, y, z + d - 1)
    result.add (x + w div 2, y, z + d div 2)

proc settlementPlots*(folk: Folk): seq[BaseHull] =
  ## Include recorded overworld footprints from this settlement's companions.
  if folk.lastView.nonOverworld: return
  result = completedFootprints(folk.memory)
  for other in folkByName.values:
    if other == folk or other.memory{"__remote"}.getBool(): continue
    for plot in completedFootprints(other.memory):
      if plot notin result: result.add plot

proc saveBuildingFootprint*(folk: Folk, kind: string, origin: BlockPos, width, depth: int) =
  ## Persist verified completed building footprints in shared basePlan (#91) and extend exact hull.
  if folk.memory.isNil or folk.memory.kind != JObject or kind.len == 0: return
  if kind in ["fortress_wall", "perimeter_wall"]: return
  let w = max(1, width)
  let d = max(1, depth)
  let candidate = folk.memory.copy()
  if not candidate.hasKey("basePlan"): candidate["basePlan"] = newJObject()
  if candidate["basePlan"].kind != JObject: return
  let plan = candidate["basePlan"]
  let original = kind.startsWith("ascii:")
  let key = if original: "originalPlots" else: "buildings"
  if not plan.hasKey(key) or plan[key].kind != JArray:
    plan[key] = newJArray()
  var arr = plan[key]
  for entry in arr:
    if entry.kind == JObject and entry{"kind"}.getStr() == kind and
        entry{"x"}.getInt(low(int)) == origin.x and
        entry{"y"}.getInt(low(int)) == origin.y and
        entry{"z"}.getInt(low(int)) == origin.z:
      return
  arr.add %*{"kind": kind, "x": origin.x, "y": origin.y, "z": origin.z, "w": w, "d": d}
  let maxPlots = if original: 96 else: 32
  while arr.len > maxPlots:
    arr.elems.delete(0)
  let curExact = folk.observedExactHull()
  if curExact.isSome and not original:
    var ex = curExact.get()
    ex.minX = min(ex.minX, origin.x)
    ex.maxX = max(ex.maxX, origin.x + w - 1)
    ex.minZ = min(ex.minZ, origin.z)
    ex.maxZ = max(ex.maxZ, origin.z + d - 1)
    plan["doorHull"] = %*[ex.minX, ex.minZ, ex.maxX, ex.maxZ]
    plan["hull"] = %*[ex.minX - BuildingDepth, ex.minZ - BuildingDepth,
      ex.maxX + BuildingDepth, ex.maxZ + BuildingDepth]
  if ($candidate).len > MaxMemoryBytes: return
  folk.memory = candidate
  folk.memoryDirty = true

proc loadMinePlan*(folk: Folk) =
  ## Restore the protected surface and last observed exit without trusting it as a clear path.
  if folk.task.kind == tkTidyBase and not folk.lastView.nonOverworld:
    if folk.task.mineHull.isNone:
      folk.task.mineHull = folk.observedExactHull()
    if folk.task.protectedBuildings.len == 0:
      folk.task.protectedBuildings = folk.observedBuildings()
    return
  if folk.task.kind == tkBuild and not folk.lastView.nonOverworld:
    if folk.task.mineHull.isNone:
      folk.task.mineHull = folk.observedExactHull()
    if folk.task.buildAdditive and folk.task.buildPhase in {bsPickSite, bsCheckSiteReach, bsSurveySite}:
      folk.task.completedPlots = folk.settlementPlots()
    return
  if folk.task.kind notin {tkMineResource, tkEscapePit, tkUndergroundEscape} or folk.lastView.nonOverworld or folk.task.minePlanLoaded: return
  folk.task.minePlanLoaded = true
  folk.task.mineHull = folk.observedHull
  let
    home = folk.memory{"idle", "home"}
    plan = folk.memory{"basePlan"}
    steps = plan{"mineSteps"}
  if home != nil and home.hasKey("x") and home.hasKey("y") and home.hasKey("z"):
    let origin: BlockPos = (home["x"].getInt(), home["y"].getInt(), home["z"].getInt())
    folk.task.mineHome = some(origin)
    let view = folk.lastView
    if folk.task.kind == tkMineResource and folk.task.mineUnderground and not folk.task.mineAscending and
        view.onGround and not (view.inWater or view.headInWater or view.inLava) and
        view.y in (origin.y - 3).float..(origin.y + 6).float:
      let
        feet: BlockPos = (floor(view.x).int, floor(view.y).int, floor(view.z).int)
        hull = folk.observedExactHull()
        farm = folk.observedFarmBed()
      if dist2(view.x, view.z, origin.x.float, origin.z.float) <= 14.0 or
          (hull.isSome and hull.get().contains(feet.x, feet.z)) or
          (farm.isSome and abs(feet.y - farm.get().y) <= 1 and
            abs(feet.x - farm.get().x) <= 6 and abs(feet.z - farm.get().z) <= 6):
        # Return to the grounded place we actually left within the settlement.
        # The home centroid may be across a ravine or behind another perimeter.
        folk.task.mineReturnAnchor = some(feet)
  if steps != nil and steps.kind == JArray:
    for p in steps:
      if p.kind == JArray and p.len == 3:
        folk.task.mineRoute.add (p[0].getInt(), p[1].getInt(), p[2].getInt())
  let sign = plan{"mineSign"}
  if sign != nil and sign.kind == JArray and sign.len == 3:
    folk.task.mineSign = some((sign[0].getInt(), sign[1].getInt(), sign[2].getInt()))

proc guardExcavation*(folk: Folk) =
  ## The bridge casts again after turning. Only swing along the checked ray.
  if not folk.action.mine or folk.task.kind notin {tkMineResource, tkEscapePit, tkUndergroundEscape}: return
  let v = folk.lastView
  if not v.nonOverworld and folk.task.mineHome.isNone:
    folk.action.mine = false
    if v.headInWater: folk.action.jump = true
    folk.task.blockedMine("No home available to check the dig boundary. Stopped without digging.")
    return
  if not v.nonOverworld: folk.task.mineHull = folk.observedHull
  let digBlocked =
    if folk.task.kind == tkUndergroundEscape:
      not folk.task.canEscapeDigBlock(folk.task.tidyBlocks, v.look, v.lookBlock,
        v.hasUsablePickaxe())
    else:
      folk.task.protectedDig(v.look, v.lookBlock)
  if not v.hasLook or digBlocked or
      abs(folk.action.yaw-v.yaw) > 0.1 or abs(folk.action.pitch-v.pitch) > 0.1:
    folk.action.mine = false
  else:
    folk.action.yaw = v.yaw
    folk.action.pitch = v.pitch

proc saveMinePlan*(folk: Folk) =
  ## Persist observed stairs before backtracking consumes the working waypoint stack.
  if folk.task.kind != tkMineResource or folk.lastView.nonOverworld: return
  let path = folk.task.mineWaypoints
  if path.len < 2 or folk.task.minePhase == mnReturnSurface or
      folk.task.mineSavedLength == path.len: return
  folk.task.mineSavedLength = path.len
  if folk.task.mineRoute.len >= path.len and folk.task.mineRoute[0] == path[0]: return
  let candidate = folk.memory.copy()
  if not candidate.hasKey("basePlan"): candidate["basePlan"] = newJObject()
  let plan = candidate["basePlan"]
  if folk.task.mineSign.isSome:
    let p = folk.task.mineSign.get()
    plan["mineSign"] = %*[p.x, p.y, p.z]
  let steps = newJArray()
  for p in path: steps.add %*[p.x, p.y, p.z]
  plan["mineSteps"] = steps
  if ($candidate).len > MaxMemoryBytes:
    folk.task.blockedMine("Unable to retain the route back to the mine entrance.")
    return
  folk.memory = candidate
  folk.memoryDirty = true
