## Plan ordinary drop-off transfers from actual labels and observed slots.

import
  std/algorithm,
  ../observations/queries,
  ../storage_skills,
  ./supply

type
  DropOffLoad* = object
    item*, category*: string
    slot*, count*: int

  DropOffBalance* = object
    count*, baseline*, collected*, stored*: int

  DropOffAction* = enum
    finished, collect, deliver, changed

  DropOffStep* = object
    action*: DropOffAction
    count*: int

  DropOffContents* = object
    known*, unknown*: int

proc ordinaryDropOffCategory*(item: string, ordinary, slotObserved: bool): string =
  ## Only a recognized ordinary stack in an observed slot is sortable.
  if ordinary and slotObserved: stockCategory(item)
  else: ""

proc dropOffChests*(chests: openArray[ObservedChest]; x, y, z: float64): seq[BlockPosition] =
  ## Labels describe the purpose of the source, without a registration requirement.
  var identified: seq[ObservedChest]
  for chest in chests:
    for label in chest.labels:
      if storageLabelCategory(label) == "inbox":
        identified.add chest
        break
  chestDestinations(identified, x, y, z, "Drop Off", "")

proc dropOffLoads*(stacks: openArray[MaterialStack]): seq[DropOffLoad] =
  ## Select ordinary recognized cargo, keeping the exact observed physical slots.
  for stack in stacks:
    if not stack.plain or stack.count <= 0 or stack.slot < 0: continue
    let category = stockCategory(stack.item)
    if category != "" and category != "inbox":
      result.add DropOffLoad(item: stack.item, category: category, slot: stack.slot, count: min(64, stack.count))
  result.sort(proc(a, b: DropOffLoad): int = cmp((a.item, a.slot), (b.item, b.slot)))

proc dropOffContents*(stacks: openArray[MaterialStack]): DropOffContents =
  ## Report what is sortable and what will be left in place.
  for stack in stacks:
    if stack.count <= 0: continue
    let category = stockCategory(stack.item)
    if stack.plain and stack.slot >= 0 and category != "" and category != "inbox":
      result.known += stack.count
    else:
      result.unknown += stack.count

proc dropOffStep*(batch: DropOffBalance; carried: int): DropOffStep =
  ## Credit only confirmed transfers and protect the ordinary inventory already carried.
  if carried != batch.baseline + batch.collected - batch.stored:
    return DropOffStep(action: changed)
  if batch.collected == 0: return DropOffStep(action: collect, count: batch.count)
  if batch.collected > batch.stored: return DropOffStep(action: deliver, count: batch.collected - batch.stored)
  DropOffStep(action: finished)
