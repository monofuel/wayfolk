## Merge a matching lower slab in place. Ordinary placement treats a matching item as complete.
import
  std/[json, options, strformat, strutils],
  ./[nav, types]

proc acceptSlab*(task: var BotTask, view: ActorView, reply: string) =
  ## Require an inspected lower half and later a double slab with a one-item debit.
  task.finished = true
  task.ok = false
  task.message = "Couldn't confirm the slab transition."
  try:
    let
      doc = parseJson(reply)
      count = view.countCarried(task.targetItem)
      shape = doc{"slabType"}.getStr()
    if not doc{"ok"}.getBool() or not task.targetItem.endsWith("_slab") or
        doc{"block"}.getStr() != task.targetItem or doc{"waterlogged"}.getBool(true): return
    if shape == "double" and (not task.slabUsed or count == task.slabSupply - 1):
      task.ok = true
      task.message = "Verified the double slab."
    elif shape == "bottom" and not task.slabUsed and count > 0:
      task.slabSupply = count
      task.slabObserved = true
      task.finished = false
      task.message = ""
  except JsonParsingError:
    task.message = "Couldn't read the slab shape."

proc stepJoin*(task: var BotTask, view: ActorView, input: var ActorInput,
    query: var Option[BotQueryReq]) =
  ## Require the player to be aimed at the upper face of this exact lower slab.
  let p = task.targetPos
  if not task.slabObserved or task.slabUsed:
    query = some(BotQueryReq(kind: "inspect", payload: $(%*{"x": p.x, "y": p.y, "z": p.z})))
    return
  let slot = view.findSlot(task.targetItem)
  if slot < 0 or view.countCarried(task.targetItem) != task.slabSupply or task.chopTicks >= 15:
    task.finished = true
    task.ok = false
    task.message = &"Couldn't safely merge the slab at {p.x}, {p.y}, {p.z}."
    return
  inc task.chopTicks
  aimAt(view, p.x.float64 + 0.5, p.y.float64 + 0.48, p.z.float64 + 0.5, input)
  if slot >= 9:
    input.swapFrom = slot.int8
    input.swapTo = 0
  elif view.selectedSlot != slot:
    input.selectSlot = slot.int8
  elif view.onGround and view.hasLook and view.look == p and view.lookFace == 1 and
      view.lookBlock == task.targetItem and abs(view.yaw - input.yaw) < 0.1 and
      abs(view.pitch - input.pitch) < 0.1:
    input.use = true
    task.slabUsed = true
