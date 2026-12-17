## Carry observed mine access between jobs in the companion's existing world memory.

import
  std/[json, options],
  ../bot/[mine_routes, types],
  ./[actors, memory_store]

proc loadMinePlan*(folk: Folk) =
  ## Restore the protected surface and last observed exit without trusting it as a clear path.
  if folk.task.kind notin {tkMineResource,tkEscapePit} or folk.lastView.nonOverworld or folk.task.minePlanLoaded: return
  folk.task.minePlanLoaded = true
  let
    home = folk.memory{"idle", "home"}
    plan = folk.memory{"basePlan"}
    steps = plan{"mineSteps"}
  if home != nil and home.hasKey("x") and home.hasKey("y") and home.hasKey("z"):
    folk.task.mineHome = some((home["x"].getInt(), home["y"].getInt(), home["z"].getInt()))
  if steps != nil and steps.kind == JArray:
    for p in steps:
      if p.kind == JArray and p.len == 3:
        folk.task.mineRoute.add (p[0].getInt(), p[1].getInt(), p[2].getInt())
  let sign = plan{"mineSign"}
  if sign != nil and sign.kind == JArray and sign.len == 3:
    folk.task.mineSign = some((sign[0].getInt(), sign[1].getInt(), sign[2].getInt()))

proc guardExcavation*(folk: Folk) =
  ## The bridge casts again after turning. Only swing along the checked ray.
  if not folk.action.mine or folk.task.kind notin {tkMineResource,tkEscapePit}: return
  let v = folk.lastView
  if not v.nonOverworld and folk.task.mineHome.isNone:
    folk.action.mine = false
    if v.headInWater: folk.action.jump = true
    folk.task.blockedMine("No home available to check the dig boundary. Stopped without digging.")
    return
  if not v.hasLook or
      folk.task.protectedDig(v.look,v.lookBlock) or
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
