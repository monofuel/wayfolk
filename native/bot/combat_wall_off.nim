## P1 cave 2-block tunnel wall-off reflex (#147): when overwhelmed by close hostiles
## in a confined/underground spot while carrying barrier blocks, seal the tunnel with up
## to two vertical blocks between the bot and the hostile cluster before eating/retreating.

import
  std/[math, options],
  ./[mine_types, task_phases, types]

const
  WallOffBarrierItems* = ["cobblestone", "dirt", "cobbled_deepslate"]
  ## Barrier blocks that can seal a tunnel; checked in priority order.
  WallOffUndergroundY* = 64.0
  ## Below sea level counts as cave/mine context; open terrain kites/retreats instead.

proc wallOffBarrierItem*(view: ActorView): string =
  ## Return the first carried barrier block item, or "" when none is held.
  for item in WallOffBarrierItems:
    if view.findSlot(item) >= 0: return item
  ""

proc wallOffTriggered*(view: ActorView, task: BotTask): bool =
  ## True when a confined/underground swarm overwhelms the bot and barrier blocks are on hand.
  if view.nonOverworld: return false        # never wall off in the Nether
  if view.y >= WallOffUndergroundY: return false  # open terrain: kite/retreat instead
  if wallOffBarrierItem(view) == "": return false
  let close = view.threatCount
  if close >= 3: return true               # 3+ close hostiles
  if view.health <= 10.0 and close >= 2: return true  # low HP with 2+ attackers
  false

proc wallOffCell*(view: ActorView, task: BotTask): Option[BlockPos] =
  ## Compute a 1-block-wide barrier cell between the bot and the nearest hostile cluster.
  var hx = view.x + view.threatDx.float64
  var hz = view.z + view.threatDz.float64
  if not view.threatPresent and task.combatHostiles.len > 0:
    var bestD = 1e18
    for h in task.combatHostiles:
      let d = dist2(view.x, view.z, h.x, h.z)
      if d < bestD:
        bestD = d
        hx = h.x
        hz = h.z
  var dx = hx - view.x
  var dz = hz - view.z
  let n = hypot(dx, dz)
  if n < 0.05: return none(BlockPos)
  dx /= n
  dz /= n
  # Place the wall ~1.5 blocks toward the hostiles, at the bot's Y level.
  let wx = floor(view.x + dx * 1.5).int
  let wz = floor(view.z + dz * 1.5).int
  let by = floor(view.y).int
  # Never seal the bot's own cell (that would trap the bot inside the wall).
  if wx == floor(view.x).int and wz == floor(view.z).int: return none(BlockPos)
  some((wx, by, wz))