## Targeted survival mining must observe the selected cell before and after breaking it.
import
  std/[json, options, strformat, strutils],
  ./[nav, types]

const
  WallSignOffset = 0.44
  WallTorchOffset = 0.32
  AlignmentDegrees = 0.1
  AimTicks = 12
  PickupTicks = 100
  MainSlots = 36

proc inspectTarget*(task: BotTask): BotQueryReq =
  ## Ask about the requested cell, independent of the actor's current view.
  let p = task.targetPos
  BotQueryReq(kind: "inspect", payload: $(%*{"x": p.x, "y": p.y, "z": p.z}))

proc pickupFits*(view: ActorView, item: string): bool =
  ## Check ordinary inventory slots before breaking a container or sign.
  let limit = if item.endsWith("_sign"): 16 else: 64
  var used = 0
  for stack in view.inventory:
    if stack.slot notin 0..<MainSlots or stack.count <= 0: continue
    if stack.item == item and stack.count < limit: return true
    inc used
  used < MainSlots

proc acceptTarget*(task: var BotTask, reply: string, view = ActorView()) =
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
        if task.minePickup.len > 0:
          task.mineCollecting = true
          task.finished = false
          task.status = "collecting " & task.minePickup
          task.deadlineTick = view.tick + PickupTicks
          task.nav = initNav(p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5, 0.45)
          return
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
    if name in ["chest", "trapped_chest", "barrel"] or
        (name.endsWith("_sign") and not name.endsWith("_wall_sign") and not name.endsWith("_hanging_sign")):
      task.minePickup = name
    elif name.endsWith("_wall_sign"):
      task.minePickup = name.replace("_wall_sign", "_sign")
    elif name == "wall_torch":
      task.minePickup = "torch"
    if task.minePickup.len > 0:
      if not view.pickupFits(task.minePickup):
        task.message = "No room to collect " & task.minePickup & "."
        return
      for drop in view.drops:
        if drop.item == task.minePickup and dist3(drop.x, drop.y, drop.z,
            p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5) < 2.0:
          task.message = "There is already a matching drop beside this block."
          return
      task.mineCarried = view.countCarried(task.minePickup)
    task.targetItem = name
    task.mineFace = doc{"facing"}.getStr()
    task.finished = false
    task.message = ""
  except JsonParsingError:
    task.message = "The block inspection returned invalid data."

proc alignTarget*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Aim into the backing edge of thin mounted blocks. Never swing through adjacent cover.
  let p = task.targetPos
  var
    x = p.x.float64 + 0.5
    z = p.z.float64 + 0.5
    height = if task.targetItem == "snow": 0.0625 elif task.targetItem == "torch": 0.25 else: 0.5
  let isTrapdoor = task.targetItem.endsWith("_trapdoor")
  if task.targetItem == "vine":
    # A hanging vine can have only a one-pixel outline on one side.
    # Try the faces without swinging unless the actual ray confirms the vine.
    case task.chopTicks div 3
    of 0: x -= 0.47
    of 1: x += 0.47
    of 2: z -= 0.47
    of 3: z += 0.47
    else: discard
  elif isTrapdoor:
    # Closed floor/ceiling trapdoors occupy only 3/16 of the block; open ones hug their hinge face.
    case task.chopTicks div 3
    of 0: height = 0.09
    of 1: height = 0.91
    of 2:
      case task.mineFace
      of "north": z += WallSignOffset
      of "south": z -= WallSignOffset
      of "east": x -= WallSignOffset
      of "west": x += WallSignOffset
      else: discard
    else: discard
  if task.targetItem.endsWith("_wall_sign") or task.targetItem in ["wall_torch", "ladder"]:
    let offset = if task.targetItem == "wall_torch": WallTorchOffset else: WallSignOffset
    case task.mineFace
    of "north": z += offset
    of "south": z -= offset
    of "east": x -= offset
    of "west": x += offset
    else: discard
  aimAt(view, x, p.y.float64 + height, z, input)
  inc task.chopTicks
  if view.hasLook and view.look == p and view.lookBlock == task.targetItem and
      abs(input.pitch - view.pitch) < AlignmentDegrees and abs(input.yaw - view.yaw) < AlignmentDegrees:
    # Thin blocks take several survival swings. Hold the hitting face until the ray changes.
    if task.targetItem == "vine" or isTrapdoor: dec task.chopTicks
    task.mineAttempted = true
    input.mine = true
  elif task.mineAttempted or task.chopTicks > AimTicks:
    query = some(task.inspectTarget())

proc collectTarget*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Only follow a matching drop near the cleared cell. Never mine while collecting.
  let
    gained = view.countCarried(task.minePickup) - task.mineCarried
    p = task.targetPos
  if gained != 0 or view.tick >= task.deadlineTick:
    task.finished = true
    task.ok = gained == 1
    task.message = if task.ok: &"Recovered {task.minePickup} at {p.x}, {p.y}, {p.z}."
      else: &"Cleared {p.x}, {p.y}, {p.z} but could not confirm pickup of one {task.minePickup}."
    return
  for drop in view.drops:
    if drop.item == task.minePickup and drop.count == 1 and
        dist3(drop.x, drop.y, drop.z, p.x.float64 + 0.5, p.y.float64, p.z.float64 + 0.5) < 1.8 and
        abs(drop.y - view.y) < 0.6:
      # Drops bounce against walls. Aim inside the cleared cell while the
      # dropped stack is still in it, leaving room for the actor's hitbox.
      let sameCell = drop.x >= p.x.float64 and drop.x < p.x.float64 + 1 and
        drop.z >= p.z.float64 and drop.z < p.z.float64 + 1
      task.nav.targetX = if sameCell: p.x.float64 + 0.5 else: drop.x
      task.nav.targetY = drop.y
      task.nav.targetZ = if sameCell: p.z.float64 + 0.5 else: drop.z
      discard stepNav(view, task.nav, input, query)
      return
