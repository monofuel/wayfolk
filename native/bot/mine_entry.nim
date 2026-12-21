## Find a walkable, reversible entrance to a player-marked mine flight.

import
  std/[math, options, strformat, tables],
  ./[mine_routes, mine_shaft, nav, types]

const
  LandingRadius = 4
  LandingBelow = 6
  LandingAbove = 3
  Directions = [(1,0), (-1,0), (0,1), (0,-1)]

proc signedEntranceSurvey*(sign: BlockPos, nonOverworld: bool): BotQueryReq =
  ## See below the lowest landing through both checked treads and their support.
  let
    bottom = max(if nonOverworld: 0 else: -64, sign.y - 10)
    top = min(if nonOverworld: 255 else: 319, sign.y + 5)
  BotQueryReq(kind: "region",
    payload: &"{sign.x-7},{bottom},{sign.z-7},{sign.x+7},{top},{sign.z+7}")

proc walkable(blocks: Table[BlockPos, string], p: BlockPos): bool =
  blocks.supportedTread(p) and signedClearance(blocks.getOrDefault(p)) and
    signedClearance(blocks.getOrDefault((p.x,p.y+1,p.z)))

proc stepDown(blocks: Table[BlockPos, string], sign, p: BlockPos, dx, dz: int): Option[BlockPos] =
  let next: BlockPos = (p.x+dx,p.y-1,p.z+dz)
  if insideRamp(sign,next) and blocks.walkable(next) and
      signedClearance(blocks.getOrDefault((next.x,next.y+2,next.z))) and
      blocks.verifyReturnStepWalkable(next,p).ok:
    some(next)
  else: none(BlockPos)

proc flightDepth(blocks: Table[BlockPos, string], sign, landing: BlockPos, dx, dz: int): int =
  ## Walk up to three descending steps, allowing an elbow after the first tread.
  let first = blocks.stepDown(sign,landing,dx,dz)
  if first.isNone: return
  for (nextX,nextZ) in [(dx,dz),(dz,-dx),(-dz,dx)]:
    let next = blocks.stepDown(sign,first.get,nextX,nextZ)
    if next.isSome:
      result = max(result, if blocks.stepDown(sign,next.get,nextX,nextZ).isSome: 3 else: 2)

proc findSignedEntrance*(task: var BotTask, view: ActorView, blocks: Table[BlockPos, string]): bool =
  ## Enumerate supported standing heights beneath roofs, rather than taking the highest solid block.
  let sign = task.mineSign.get()
  var
    best: BlockPos
    bestDir: tuple[dx,dz: int]
    bestScore = Inf
  for x in sign.x-LandingRadius..sign.x+LandingRadius:
    for z in sign.z-LandingRadius..sign.z+LandingRadius:
      for y in countdown(sign.y+LandingAbove,sign.y-LandingBelow):
        let p: BlockPos = (x,y,z)
        if p in task.skippedTrees or not insideRamp(sign,p) or not blocks.walkable(p): continue
        for (dx,dz) in Directions:
          var depth = blocks.flightDepth(sign,p,dx,dz)
          let direct = depth >= 2
          if not direct:
            let next: BlockPos = (x+dx,y,z+dz)
            if insideRamp(sign,next) and blocks.walkable(next):
              for (tx,tz) in [(dx,dz),(dz,-dx),(-dz,dx)]:
                depth = max(depth,blocks.flightDepth(sign,next,tx,tz))
          if depth < 2: continue
          let score = dist2(view.x,view.z,x.float+0.5,z.float+0.5) +
            abs(view.y-y.float) - 12.0*depth.float + (if direct: 0.0 else: 2.0)
          if score < bestScore:
            bestScore = score
            best = p
            bestDir = (dx,dz)
  if bestScore == Inf: return
  (task.mineDirX,task.mineDirZ) = bestDir
  task.mineSteps = 0
  task.mineTurns = 0
  task.mineBypassSteps = 0
  task.mineWaypoints = @[best]
  task.nav = initNav(best.x.float+0.5,best.y.float,best.z.float+0.5)
  task.nav.radius = 0.18
  task.minePhase = mnWalkShaft
  task.status = &"reusing existing mineshaft entrance at {best.x}, {best.y}, {best.z}"
  true
