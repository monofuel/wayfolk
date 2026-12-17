## Targeted survival mining must observe the selected cell before and after breaking it.
import
  std/[json, options, strformat, strutils],
  ./[nav, types]

const
  WallSignOffset = 0.44
  AlignmentDegrees = 0.1
  AimTicks = 12

proc inspectTarget*(task: BotTask): BotQueryReq =
  ## Ask about the requested cell, independent of the actor's current view.
  let p = task.targetPos
  BotQueryReq(kind: "inspect", payload: $(%*{"x": p.x, "y": p.y, "z": p.z}))

proc acceptTarget*(task: var BotTask, reply: string) =
  ## Reject an unobservable inventory or an unchanged target after losing line of sight.
  let p = task.targetPos
  task.finished = true
  task.ok = false
  task.message = &"Could not verify the block at {p.x}, {p.y}, {p.z}."
  try:
    let
      doc = parseJson(reply)
      name = doc{"block"}.getStr()
    if doc.kind != JObject or not doc{"ok"}.getBool() or name.len == 0: return
    if task.targetItem.len > 0:
      if task.mineAttempted and name in ["air", "cave_air", "void_air", "water"]:
        task.ok = true
        task.message = &"Mined block at {p.x}, {p.y}, {p.z}."
      else:
        task.message = &"Still found {name} at {p.x}, {p.y}, {p.z}."
      return
    if name in ["air", "cave_air", "void_air", "water", "lava"]: return
    if name in ["chest", "trapped_chest", "barrel"] or name.endsWith("shulker_box") or
        doc.hasKey("containerSlots"):
      let items = doc{"items"}
      if doc{"containerSlots"}.getInt() <= 0 or items == nil or items.kind != JArray or items.len != 0:
        task.message = "I can't confirm that container is empty."
        return
    task.targetItem = name
    task.mineFace = doc{"facing"}.getStr()
    task.finished = false
    task.message = ""
  except JsonParsingError:
    task.message = "The block inspection returned invalid data."

proc alignTarget*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Aim into the thin backing edge of a wall sign. Never swing through adjacent cover.
  let p = task.targetPos
  var
    x = p.x.float64 + 0.5
    z = p.z.float64 + 0.5
  if task.targetItem.endsWith("_wall_sign"):
    case task.mineFace
    of "north": z += WallSignOffset
    of "south": z -= WallSignOffset
    of "east": x -= WallSignOffset
    of "west": x += WallSignOffset
    else: discard
  aimAt(view, x, p.y.float64 + 0.5, z, input)
  inc task.chopTicks
  if view.hasLook and view.look == p and view.lookBlock == task.targetItem and
      abs(input.pitch - view.pitch) < AlignmentDegrees and abs(input.yaw - view.yaw) < AlignmentDegrees:
    task.mineAttempted = true
    input.mine = true
  elif task.mineAttempted or task.chopTicks > AimTicks:
    query = some(task.inspectTarget())
