## Audit closed gates and replace an observed outlier using survival controls.

import
  std/[json, math, options, strformat, strutils, tables],
  ./[exact_mine, nav, types, yard]

const GatePhases* = {rdGateScan..rdGateClosedRead}

proc gateLane*(cells: Table[BlockPos,string], p: BlockPos,
    actor = none(BlockPos)): tuple[facing: string, stand: BlockPos] =
  ## Require an unambiguous fence line, a solid sill and a clear work position.
  template support(x,z: int): bool =
    (let b = cells.getOrDefault((x,p.y-1,z)); ground(b) or b == "dirt_path" or
      b.endsWith("_slab") or b.endsWith("_planks"))
  if not cells.getOrDefault(p).endsWith("_fence_gate") or
      not support(p.x,p.z): return
  template fence(x,z: int): bool =
    (let b = cells.getOrDefault((x,p.y,z)); b.endsWith("_fence") or b.endsWith("_fence_gate") or b.endsWith("_wall") or
      b in ["cobblestone","cobbled_deepslate","stone_bricks","deepslate_bricks"])
  let alongX = fence(p.x-1,p.z) and fence(p.x+1,p.z)
  let alongZ = fence(p.x,p.z-1) and fence(p.x,p.z+1)
  if alongX == alongZ: return
  let preferred = if actor.isSome and
    (if alongZ: actor.get().x > p.x else: actor.get().z > p.z): 1 else: -1
  for side in [preferred,-preferred]:
    let
      x = p.x + (if alongZ: side else: 0)
      z = p.z + (if alongX: side else: 0)
    if support(x,z) and
        cells.getOrDefault((x,p.y,z)) in ["","air","snow","torch","wall_torch"] and
        cells.getOrDefault((x,p.y+1,z)) in ["","air"]:
      return ((if alongX: "north" else: "west"), (x,p.y,z))

proc nextGate(task: var BotTask) =
  ## Advance the bounded audit after a good, inaccessible or repaired gate.
  if task.candidateIdx >= task.candidates.len:
    task.finished = true
    task.ok = task.targetCount == 0
    task.message = &"Gate audit checked {task.candidates.len} gates and verified {task.tidyFilled} repairs."
    if not task.ok: task.message.add &" Could not close {task.targetCount} open gates."
    return
  task.targetPos = task.candidates[task.candidateIdx]
  inc task.candidateIdx
  task.roadPhase = rdGateNeighbors

proc deferGateClose(task: var BotTask) =
  inc task.targetCount
  task.nextGate()

proc playerAtGate(view: ActorView, p: BlockPos): bool =
  for player in view.players:
    if abs(player.y-p.y.float) <= 2 and dist2(player.x,player.z,p.x.float+0.5,p.z.float+0.5) < 3:
      return true

proc endGate(task: var BotTask, message: string) =
  ## Report an unfinished repair once the host or game rejects it.
  task.finished = true
  task.ok = false
  task.message = message

proc gateReply*(task: var BotTask, view: ActorView, kind, reply: string) =
  ## Check the observed facing and confirm the final closed gate from the world.
  let p = task.targetPos
  let doc = if kind == "region": newJObject() else:
    (try: parseJson(reply) except JsonParsingError: newJObject())
  case task.roadPhase
  of rdGateScan:
    let rows = doc{"rows"}
    if rows.isNil or rows.kind != JArray:
      task.endGate("Gate survey unavailable.")
      return
    for row in rows:
      let q: BlockPos = (row{"x"}.getInt(),row{"y"}.getInt(),row{"z"}.getInt())
      if abs(q.y-task.tidyCenter.y) <= 5 and q notin task.candidates: task.candidates.add q
      task.roadCenter = q
    inc task.tidyTileIdx
    if rows.len == 16 and doc{"truncated"}.getBool() and task.tidyTileIdx < 3: return
    task.nextGate()
  of rdGateNeighbors:
    if reply.startsWith("error:"):
      task.nextGate()
      return
    var cells: Table[BlockPos,string]
    try:
      for row in reply.split(';'):
        let f = row.split(',')
        if f.len != 4: break
        cells[(parseInt(f[0]),parseInt(f[1]),parseInt(f[2]))] = f[3]
    except ValueError:
      cells.clear()
    let feet: BlockPos = (floor(view.x).int,floor(view.y).int,floor(view.z).int)
    let lane = gateLane(cells, p, some(feet))
    if lane.facing == "":
      task.nextGate()
      return
    task.targetItem = cells[p]
    task.placementFacing = lane.facing
    task.roadStart = lane.stand
    task.status = &"checking gate alignment at {p}"
    task.roadPhase = rdGateRead
  of rdGateRead:
    let facing = doc{"facing"}.getStr()
    let sameAxis = (facing in ["north","south"]) == (task.placementFacing == "north")
    if not doc{"ok"}.getBool() or doc{"block"}.getStr() != task.targetItem or
        not doc.hasKey("open") or facing notin ["north","south","east","west"]:
      task.nextGate()
      return
    let needsClosing = doc{"open"}.getBool() and not doc{"powered"}.getBool()
    if not needsClosing and (sameAxis or doc{"open"}.getBool()):
      task.nextGate()
      return
    if not needsClosing and not view.pickupFits(task.targetItem):
      task.endGate(&"No room to recover the rotated gate at {p}.")
      return
    task.mineFace = if needsClosing: "" else: facing
    let stand = task.roadStart
    if needsClosing:
      # Settle clear of the gate's occupied-block check without crossing the
      # open leaf just to reach a predetermined side.
      task.nav = initNav(stand.x.float+0.5+(stand.x-p.x).float*0.25,stand.y.float,
        stand.z.float+0.5+(stand.z-p.z).float*0.25)
      task.nav.radius = 0.22
      task.nav.arrivalY = 0.7
    else:
      task.nav = initNav(stand.x.float+0.5,stand.y.float,stand.z.float+0.5,0.65)
    task.roadPhase = rdGateApproach
  of rdGateConfirm:
    if task.mineFace == "":
      if verifiedClosedGate(doc, task.targetItem):
        task.nextGate()
      elif doc{"ok"}.getBool() and doc{"block"}.getStr() == task.targetItem and
          doc{"open"}.getBool() and not doc{"powered"}.getBool() and not view.playerAtGate(p) and
          not view.hasAdjacentPressurePlate(p):
        task.chopTicks = 0
        task.roadPhase = rdGateClose
        task.status = &"closing open fence gate at {p}"
      else:
        task.deferGateClose()
    elif doc{"block"}.getStr() == task.targetItem and doc{"facing"}.getStr() == task.mineFace and
        doc.hasKey("open") and not doc{"open"}.getBool():
      task.chopTicks = 0
      task.mineAttempted = false
      task.roadPhase = rdGateMine
    else:
      task.nextGate()
  of rdGateClose:
    if verifiedClosedGate(doc, task.targetItem):
      task.roadPhase = rdGateClosedRead
    else:
      task.deferGateClose()
  of rdGateClosedRead:
    if verifiedClosedGate(doc, task.targetItem):
      inc task.tidyFilled
      task.nextGate()
    else:
      task.deferGateClose()
  of rdGateMine:
    if doc{"block"}.getStr() == "air" and task.mineAttempted:
      task.status = &"recovering the gate removed at {p}"
      task.roadPhase = rdGatePickup
      task.chopTicks = 0
    else:
      task.endGate(&"Could not safely recover the rotated gate at {p}.")
  of rdGatePlace:
    task.roadPhase = rdGateVerify
  of rdGateVerify:
    if doc{"block"}.getStr() == task.targetItem and doc{"facing"}.getStr() == task.placementFacing and
        doc.hasKey("open") and not doc{"open"}.getBool():
      inc task.tidyFilled
      task.nextGate()
    else:
      task.endGate(&"Replacement gate at {p} could not be verified.")
  else: discard

proc stepGateAudit*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Act on the confirmed gate without mining an adjacent block or a player path.
  let
    p = task.targetPos
    stand = task.roadStart
    nearby = dist3(view.x,view.y+EyeHeight,view.z,p.x.float64+0.5,p.y.float64+0.5,p.z.float64+0.5) < 4.0
    clearOfGate = max(abs(view.x-p.x.float-0.5),abs(view.z-p.z.float-0.5)) >= 0.9
  case task.roadPhase
  of rdGateScan:
    let c = task.roadCenter
    let pattern = if task.tidyTileIdx == 0: "*_fence_gate"
                  else: $(%*{"pattern":"*_fence_gate","after": &"{c.x},{c.y},{c.z}"})
    query = some(BotQueryReq(kind:"findBlocks",payload:pattern,radius:40))
  of rdGateNeighbors:
    query = some(BotQueryReq(kind:"region",payload: &"{p.x-1},{p.y-1},{p.z-1},{p.x+1},{p.y+1},{p.z+1}"))
  of rdGateRead, rdGateConfirm, rdGateVerify, rdGateClosedRead: query = some(task.inspectTarget())
  of rdGateApproach:
    if stepNav(view,task.nav,input,query) and nearby and (task.mineFace != "" or (clearOfGate and view.onGround)):
      for player in view.players:
        if dist2(player.x,player.z,p.x.float64+0.5,p.z.float64+0.5) < 5.0:
          task.endGate(&"A player is using the gateway at {p}.")
          return
      task.roadPhase = rdGateConfirm
    elif task.nav.failed:
      if task.mineFace == "": task.deferGateClose()
      else: task.nextGate()
  of rdGateClose:
    if not nearby or not clearOfGate or view.playerAtGate(p) or
        view.hasAdjacentPressurePlate(p) or task.chopTicks >= 20:
      task.deferGateClose()
    elif view.aimToCloseGate(p, task.targetItem, task.chopTicks, input):
      query = some(BotQueryReq(kind:"interact",payload:closeGateRequest(p,task.targetItem)))
    else:
      inc task.chopTicks
  of rdGateMine:
    for player in view.players:
      if dist2(player.x,player.z,p.x.float64+0.5,p.z.float64+0.5) < 5.0:
        task.endGate(&"A player is using the gateway at {p}.")
        return
    let axe = view.findBestAxe()
    if axe in 0..8: input.selectSlot = axe.int8
    elif axe >= 9:
      input.swapFrom = axe.int8
      input.swapTo = 0
      return
    task.alignTarget(view,input,query)
  of rdGatePickup:
    if view.countCarried(task.targetItem) > 0:
      let edge = max(abs(view.x-p.x.float64-0.5),abs(view.z-p.z.float64-0.5))
      if edge > 0.81:
        task.status = &"replacing the rotated gate at {p}"
        task.roadPhase = rdGatePlace
      else:
        # The walker accepts a minimum 0.4 radius. Aim farther into the
        # surveyed stand so even the near edge of arrival clears the gate.
        let
          x = stand.x.float64+0.5+(stand.x-p.x).float64*0.25
          z = stand.z.float64+0.5+(stand.z-p.z).float64*0.25
        if task.nav.targetX != x or task.nav.targetZ != z:
          task.nav = initNav(x,stand.y.float64,z,0.4)
        discard stepNav(view,task.nav,input,query)
        if task.nav.failed: task.endGate(&"Could not step clear to replace the gate at {p}.")
      return
    inc task.chopTicks
    var dropTarget: Option[DropInfo]
    var bestDropDist = 6.5
    for d in view.drops:
      if d.item == task.targetItem:
        let distToGate = dist2(d.x, d.z, p.x.float64 + 0.5, p.z.float64 + 0.5)
        if distToGate < bestDropDist:
          bestDropDist = distToGate
          dropTarget = some(d)
    if dropTarget.isSome:
      let dt = dropTarget.get()
      if task.chopTicks == 1 or task.nav.failed or
          dist2(task.nav.targetX, task.nav.targetZ, dt.x, dt.z) > 0.6:
        task.nav = initNav(dt.x, dt.y, dt.z, 0.45)
    elif task.chopTicks == 1 or task.nav.failed:
      task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 0.4)
    if task.chopTicks > 100:
      task.endGate(&"Could not pick up the gate at {p}.")
    elif stepNav(view, task.nav, input, query):
      if dropTarget.isNone:
        task.nav = initNav(stand.x.float64 + 0.5, stand.y.float64, stand.z.float64 + 0.5, 0.4)
  of rdGatePlace:
    query = some(BotQueryReq(kind:"interact",payload: $(%*{"action":"placeBlock",
      "x":p.x,"y":p.y,"z":p.z,"item":task.targetItem,"facing":task.placementFacing})))
  else: discard
