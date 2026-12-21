## Recognize supported blind shafts and enclosed shallow basins with old fixtures.

import
  std/[algorithm, json, options, sets, strformat, strutils, tables],
  ./[exact_mine, nav, types, visual_capture, yard]

const
  ObstructionPhases* = {rdObstructionApproach..rdObstructionMine}
  Sides = [(1,0),(-1,0),(0,1),(0,-1)]

type
  YardObstruction* = object
    fill*: seq[BlockPos]
    remove*: seq[BlockPos]
    stand*: Option[BlockPos]

proc air(task: BotTask, p: BlockPos): bool =
  ## Only survey-confirmed clearance can be part of an opening.
  task.tidyLight.hasKey(p) and task.tidyBlocks.getOrDefault(p) in ["","air","cave_air","snow","grass","fern"]

proc marked(task: BotTask, p: BlockPos): bool =
  ## The sign survey protects approved routes, with an extra buffer for local fixtures.
  if task.mineAccess(p.x,p.z): return true
  for x in p.x-1..p.x+1:
    for z in p.z-1..p.z+1:
      for y in p.y-2..p.y+2:
        let b = task.tidyBlocks.getOrDefault((x,y,z))
        if b.endsWith("_sign") or b.endsWith("_rail") or b in ["rail","nether_portal"]: return true

proc rimStand(task: BotTask, p: BlockPos): Option[BlockPos] =
  ## Select ordinary dry footing beside the opening and keep two blocks of clearance.
  if ground(task.tidyBlocks.getOrDefault(p)) and
      task.air((p.x,p.y+1,p.z)) and task.air((p.x,p.y+2,p.z)):
    some((p.x,p.y+1,p.z))
  else: none(BlockPos)

proc blindHatch*(task: BotTask, p: BlockPos): YardObstruction =
  ## Require a wooden hatch over one blind ladder column enclosed below its rim.
  let hatch = task.tidyBlocks.getOrDefault(p)
  if not hatch.endsWith("_trapdoor") or hatch == "iron_trapdoor" or
      not task.air((p.x,p.y+1,p.z)) or task.marked(p): return
  var bottom = p.y-1
  var ladders: seq[BlockPos]
  while bottom >= p.y-4:
    let cell = (p.x,bottom,p.z)
    let b = task.tidyBlocks.getOrDefault(cell)
    if b == "ladder":
      ladders.add cell
    elif not task.air(cell):
      break
    dec bottom
  if ladders.len < 2 or bottom < p.y-4 or not ground(task.tidyBlocks.getOrDefault((p.x,bottom,p.z))) or
      not ground(task.tidyBlocks.getOrDefault((p.x,bottom-1,p.z))): return
  for (dx,dz) in Sides:
    for y in bottom-1..p.y-2:
      if not ground(task.tidyBlocks.getOrDefault((p.x+dx,y,p.z+dz))): return
    let bank = task.rimStand((p.x+dx,p.y-1,p.z+dz))
    if bank.isSome and result.stand.isNone: result.stand = bank
  if result.stand.isNone: return
  result.remove = @[p] & ladders
  for y in bottom+1..<p.y: result.fill.add (p.x,y,p.z)

proc closedCourt*(task: BotTask, fixture: BlockPos, grade: int): YardObstruction =
  ## Follow only small, shallow, fully enclosed floor pockets with a real fixture.
  type Column = tuple[x,z:int]
  var
    pending: seq[Column] = @[(fixture.x,fixture.z)]
    seen: HashSet[Column]
  while pending.len > 0:
    let (x,z) = pending.pop()
    if (x,z) in seen: continue
    seen.incl (x,z)
    if seen.len > 10 or abs(x-task.tidyCenter.x) >= task.tidyRadius or
        abs(z-task.tidyCenter.z) >= task.tidyRadius or task.marked((x,grade,z)) or
        not task.air((x,grade+1,z)) or not task.air((x,grade+2,z)): return YardObstruction()
    for h in grade+3..task.tidyCenter.y+3:
      if ground(task.tidyBlocks.getOrDefault((x,h,z))): return YardObstruction()
    var y = grade
    while y >= grade-2:
      let p: BlockPos = (x,y,z)
      let b = task.tidyBlocks.getOrDefault(p)
      if ground(b): break
      if b in ["torch","wall_torch"] or b.endsWith("_stairs"): result.remove.add p
      elif not task.air(p): return YardObstruction()
      result.fill.add p
      dec y
    if y == grade or y < grade-2 or not ground(task.tidyBlocks.getOrDefault((x,y-1,z))):
      return YardObstruction()
    for (dx,dz) in Sides:
      let edge: BlockPos = (x+dx,grade,z+dz)
      let b = task.tidyBlocks.getOrDefault(edge)
      if task.air(edge) or b in ["torch","wall_torch"] or b.endsWith("_stairs"):
        pending.add (edge.x,edge.z)
      else:
        for h in y..grade:
          if not ground(task.tidyBlocks.getOrDefault((edge.x,h,edge.z))): return YardObstruction()
        let bank = task.rimStand(edge)
        if bank.isSome and result.stand.isNone: result.stand = bank
  if result.remove.len == 0 or result.stand.isNone or fixture notin result.remove: return YardObstruction()

proc planObstructedYard*(task: var BotTask): bool =
  ## Choose one proved defect and keep its exact blocks for the survival pass.
  var fixtures: seq[BlockPos]
  for p,b in task.tidyBlocks:
    if p.y in task.tidyCenter.y-3..task.tidyCenter.y+1 and
        (b.endsWith("_trapdoor") or b in ["torch","wall_torch"] or b.endsWith("_stairs")):
      fixtures.add p
  let center = task.tidyCenter
  fixtures.sort(proc(a,b: BlockPos): int =
    cmp((abs(a.x-center.x)+abs(a.z-center.z),a), (abs(b.x-center.x)+abs(b.z-center.z),b)))
  for p in fixtures:
    var plan: YardObstruction
    if task.tidyBlocks.getOrDefault(p).endsWith("_trapdoor"):
      plan = task.blindHatch(p)
    else:
      for y in max(p.y,center.y-2)..center.y:
        plan = task.closedCourt(p,y)
        if plan.stand.isSome: break
    if plan.stand.isNone or plan.fill.len == 0: continue
    task.buildingKind = "obstruction"
    task.roadStart = plan.stand.get()
    task.roadCells = move(plan.fill)
    task.roadCells.sort(proc(a,b: BlockPos): int = cmp((a.y,a.x,a.z),(b.y,b.x,b.z)))
    task.candidates = move(plan.remove)
    task.candidates.sort(proc(a,b: BlockPos): int = cmp((b.y,b.x,b.z),(a.y,a.x,a.z)))
    task.candidateIdx = 0
    task.siteBlocks.clear()
    for q in task.candidates: task.siteBlocks[q] = task.tidyBlocks[q]
    task.visualBefore = captureYardVolume(task.tidyBlocks, task.tidyLight, task.roadStart, task.roadCells, task.startedTick)
    task.visualLabel = "obstruction"
    return true

proc standBesideYard*(task: var BotTask) =
  ## Approach on the proved rim, never in the shaft being filled.
  let p = task.roadStart
  task.nav = initNav(p.x.float64+0.5,p.y.float64,p.z.float64+0.5,0.65)
  task.roadPhase = rdObstructionApproach
  task.status = "approaching the surveyed yard obstruction"

proc obstructionReply*(task: var BotTask, reply: string) =
  ## Recheck the expected block before mining and verify clearance before backfill.
  let
    doc = (try: parseJson(reply) except JsonParsingError: newJObject())
    p = task.targetPos
    b = doc{"block"}.getStr()
  if task.roadPhase == rdObstructionRead and doc{"ok"}.getBool() and b == task.siteBlocks.getOrDefault(p):
    task.targetItem = b
    task.mineFace = doc{"facing"}.getStr()
    task.mineAttempted = false
    task.chopTicks = 0
    task.roadPhase = rdObstructionMine
  elif task.roadPhase == rdObstructionMine and task.mineAttempted and b in ["air","cave_air"]:
    task.siteBlocks.del(p)
    inc task.candidateIdx
    task.roadPhase = rdWalkCell
  else:
    task.finished = true
    task.ok = false
    task.message = &"Yard obstruction at {p} could not be cleared safely."

proc stepObstruction*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Keep people off the work spot and use the existing verified exact-block mining aim.
  let p = task.targetPos
  for person in view.players:
    if dist2(person.x,person.z,p.x.float64+0.5,p.z.float64+0.5) < 5.0:
      task.finished = true
      task.message = &"Player using yard around {p}."
      return
  case task.roadPhase
  of rdObstructionApproach:
    if stepNav(view,task.nav,input,query):
      task.roadPhase = rdObstructionRead
    elif task.nav.failed:
      task.finished = true
      task.message = &"Could not reach safe footing beside {p}."
  of rdObstructionRead: query = some(task.inspectTarget())
  of rdObstructionMine:
    let axe = view.findBestAxe()
    if axe in 0..8: input.selectSlot = axe.int8
    elif axe >= 9:
      input.swapFrom = axe.int8
      input.swapTo = 0
      return
    task.alignTarget(view,input,query)
  else: discard
