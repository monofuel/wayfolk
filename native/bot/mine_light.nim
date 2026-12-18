## Require measured block light along active mine routes. A failed lighting pass
## permits walking back along existing steps, never more excavation.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[mine_routes, nav, types]

const LightPropagationTicks* = 10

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

proc torchSites*(p: BlockPos, reply: string): seq[BlockPos] =
  ## Consider an empty cell on the floor, then walls or the adjacent landing.
  ## Minecraft's own BlockPlaceContext validates the face (including stair orientation).
  if reply.len == 0 or reply.startsWith("error:"): return
  var blocks: Table[BlockPos,string]
  for row in reply.split(';'):
    let f = row.split(',')
    if f.len != 4: return @[]
    blocks[(parseInt(f[0]), parseInt(f[1]), parseInt(f[2]))] = f[3]
  const sides = [(1,0),(-1,0),(0,1),(0,-1)]
  proc support(q: BlockPos): bool =
    ## Reject liquids, fragile decor and containers before trying a real supporting face.
    let b = blocks.getOrDefault(q)
    b notin ["", "air", "water", "lava", "grass", "snow", "chest", "barrel", "ladder",
      "torch", "wall_torch", "nether_portal", "rail", "farmland"] and
      not b.endsWith("_sign") and not b.endsWith("_door")
  for dy in [0,1,-1]:
    for (dx,dz) in [(0,0),(1,0),(-1,0),(0,1),(0,-1)]:
      let q: BlockPos = (p.x+dx,p.y+dy,p.z+dz)
      if blocks.hasKey(q): continue
      if dy == -1 and (dx == 0 and dz == 0 or blocks.hasKey((q.x,p.y,q.z))): continue
      if support((q.x,q.y-1,q.z)):
        result.add q
      elif dx == 0 and dz == 0:
        for (sx,sz) in sides:
          if support((q.x+sx,q.y,q.z+sz)):
            result.add q
            break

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
      elif level notin 0..15:
        task.retreat(view)
      elif phase == mlConfirm:
        # Lighting runs asynchronously. Hold the dig and sample again without placing twice.
        if view.tick - task.mineLight.checked >= LightPropagationTicks:
          task.retreat(view)
      else:
        task.mineLight.phase = mlCraft
    of mlFloor:
      if kind == "region": task.mineLight.targets = torchSites(view.feet,reply)
      if task.mineLight.targets.len > 0:
        task.mineLight.phase = mlPlace
      else:
        task.retreat(view)
    of mlPlace:
      if kind == "interact" and parseJson(reply){"ok"}.getBool():
        task.mineLight.phase = mlConfirm
        task.mineLight.checked = view.tick
      elif task.mineLight.targets.len > 1 and view.countCarried("torch") > 0:
        task.mineLight.targets.delete(0)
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
    # Do not abort an in-progress block break (e.g. iron_ore/deepslate 23-34t, obsidian 188t)
    # on an already verified-lit cell every 20 ticks, which wipes FolkPlayer.miningProgress (#118).
    let recheck = if task.minePhase in {mnShaftDig, mnMine} and view.mining > 0.0'f32: 220 else: 20
    if view.tick - task.mineLight.checked < recheck: return false
    task.mineLight.phase = mlMeasure
  result = true
  if task.mineLight.phase == mlCraft:
    let prior = task.mineLight.crafted
    if view.countCarried("torch") == 0 and prior != "" and view.countCarried(prior) <= task.mineLight.before:
      task.retreat(view)
      return
    let item = view.nextSupply()
    if view.countCarried("torch") == 0 and item != "" and ids.getOrDefault(item) > 0:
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
    let box = &"{p.x-1},{p.y-2},{p.z-1},{p.x+1},{p.y+1},{p.z+1}"
    query = some(BotQueryReq(kind: "region", payload: box))
  of mlPlace:
    let p = task.mineLight.targets[0]
    aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.1, p.z.float64 + 0.5, input)
    let req = %*{"action":"placeBlock","x":p.x,"y":p.y,"z":p.z,"item":"torch"}
    query = some(BotQueryReq(kind: "interact", payload: $req))
  else: discard
