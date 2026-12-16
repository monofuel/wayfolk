## Require measured block light along active mine routes. A failed lighting pass
## permits walking back along existing steps, never more excavation.

import
  std/[json, math, options, strformat, tables],
  ./[mine_routes, nav, types, yard]

proc feet(view: ActorView): BlockPos =
  ## Match the block sampled by Survival on the server.
  (floor(view.x).int, floor(view.y).int, floor(view.z).int)

proc retreat(task: var BotTask, view: ActorView) =
  ## Leave by the saved route, or stop in place if no safe route is known.
  task.mineLight.phase = mlRetreat
  if task.mineWaypoints.len == 0:
    task.blockedMine("Too dark to proceed and no stairs recorded.")
  elif task.minePhase != mnReturnSurface:
    task.transitionToSurfaceReturn(view, "Returning for more light along the existing stairs.")

proc nextSupply*(view: ActorView): string =
  ## Work backwards from the torch recipe, one verified craft at a time.
  if view.countCarried("coal") + view.countCarried("charcoal") == 0: return ""
  if view.countCarried("stick") > 0: return "torch"
  if view.countCarried("*_planks") >= 2: return "stick"
  if view.countCarried("*_log") > 0: return view.findAnyWoodPrefix() & "_planks"

proc acceptLightReply*(task: var BotTask, view: ActorView, kind, reply: string): bool =
  ## Consume only the pending lighting operation. Never infer light from a placement ACK.
  let phase = task.mineLight.phase
  if phase notin {mlMeasure, mlFloor, mlPlace, mlConfirm}: return false
  result = true
  if task.mineLight.pos != some(view.feet):
    task.mineLight = MineLight()
    return
  try:
    case phase
    of mlMeasure, mlConfirm:
      if kind != "survival":
        task.retreat(view)
        return
      let level = parseJson(reply){"blockLight"}.getInt(-1)
      if level > 2 and level <= 15:
        task.mineLight.phase = mlReady
        task.mineLight.checked = view.tick
      elif level < 0 or phase == mlConfirm:
        task.retreat(view)
      else:
        task.mineLight.phase = mlCraft
    of mlFloor:
      if kind == "region" and supportedFill(view.feet, reply):
        task.mineLight.phase = mlPlace
      else:
        task.retreat(view)
    of mlPlace:
      if kind == "interact" and parseJson(reply){"ok"}.getBool():
        task.mineLight.phase = mlConfirm
      else:
        task.retreat(view)
    else: discard
  except CatchableError:
    task.retreat(view)

proc needsLight*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq], ids: Table[string, int32]): bool =
  ## Before a new step, verify light or suspend the original phase to provide it.
  if task.mineLight.phase == mlRetreat: return false
  if task.minePhase notin {mnShaftCheck, mnShaftDig, mnShaftStep, mnBranchScan, mnReturnSurface} and
      not (task.minePhase in {mnWalk, mnMine} and (task.mineUnderground or task.mineWaypoints.len > 0)): return false
  if task.minePhase == mnReturnSurface and task.mineWaypoints.len == 0: return false
  let p = view.feet
  if task.mineLight.pos != some(p):
    task.mineLight = MineLight(pos: some(p), phase: mlMeasure)
  if task.mineLight.phase == mlReady:
    if view.tick - task.mineLight.checked < 20: return false
    task.mineLight.phase = mlMeasure
  result = true
  if task.mineLight.phase == mlCraft:
    let prior = task.mineLight.crafted
    if prior != "" and view.countCarried(prior) <= task.mineLight.before:
      task.retreat(view)
      return
    let item = view.nextSupply()
    if view.countCarried("torch") < 4 and item != "" and ids.getOrDefault(item) > 0:
      task.mineLight.crafted = item
      task.mineLight.before = view.countCarried(item)
      input.craft = true
      input.craftItem = ids[item]
      return
    if view.countCarried("torch") < 1:
      task.retreat(view)
      return
    task.mineLight.phase = mlFloor
  case task.mineLight.phase
  of mlConfirm, mlMeasure:
    query = some(BotQueryReq(kind: "survival"))
  of mlFloor:
    let box = &"{p.x},{p.y-1},{p.z},{p.x},{p.y},{p.z}"
    query = some(BotQueryReq(kind: "region", payload: box))
  of mlPlace:
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.1, p.z.float64 + 0.5, input)
    let req = %*{"action":"placeBlock","x":p.x,"y":p.y,"z":p.z,"item":"torch"}
    query = some(BotQueryReq(kind: "interact", payload: $req))
  else: discard
