## Approach a single survival placement using real eye reach.
import
  std/[json, math, options, strformat, strutils],
  ./[nav, slab_join, types]

proc stepPlacement*(task: var BotTask, view: ActorView, input: var ActorInput,
    outQuery: var Option[BotQueryReq]) =
  ## A horizontal navigation arrival on a ledge is not arm's reach.
  let p = task.targetPos
  if view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = false
    task.message = &"Placement timed out at {p}."
    return
  if task.waitingQueryId != 0: return
  if view.headInWater: input.jump = true
  let
    x = p.x.float64 + 0.5
    y = p.y.float64 + 0.5
    z = p.z.float64 + 0.5
    dy = view.y + EyeHeight - y
  const Reach = 4.3
  if dist3(view.x, view.y + EyeHeight, view.z, x, y, z) > Reach:
    # Keep a standing margin beside the cell. If no angle remains, stop.
    let radius = sqrt(max(0.0, Reach*Reach-dy*dy))
    task.nav.radius = min(task.nav.radius, max(1.05, radius-0.15))
    if dist2(view.x, view.z, x, z) <= 1.05 or
        stepNav(view, task.nav, input, outQuery) or task.nav.failed:
      task.finished = true
      task.ok = false
      task.message = &"Cannot reach the placement at {p} from this level."
    return
  if task.joinSlab:
    task.stepJoin(view,input,outQuery)
    return
  aimAt(view,x,y,z,input)
  var req = %*{"action":"placeBlock","x":p.x,"y":p.y,"z":p.z,"item":task.targetItem}
  if task.targetItem.endsWith("_door") or task.targetItem == "chest":
    # Chest latches face the builder. Doors face away. Don't use last tick's yaw.
    let
      toward = if task.targetItem == "chest": -1.0 else: 1.0
      dx = (x-view.x)*toward
      dz = (z-view.z)*toward
      facing = if abs(dx) > abs(dz):
          (if dx > 0: "east" else: "west")
        else: (if dz > 0: "south" else: "north")
    req["facing"] = %facing
  outQuery = some(BotQueryReq(kind:"interact",payload: $req))
