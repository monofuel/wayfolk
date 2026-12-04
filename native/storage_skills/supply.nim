## Account for carried and stored portions of an existing material reservation.

type
  MaterialSupply* = object
    item*: string
    reserved*, held*: int

  MaterialStack* = object
    item*: string
    slot*, count*: int
    plain*: bool

proc materialSupply*(item: string, carried, reserved: int, previous: MaterialSupply): MaterialSupply =
  ## Keep the prior carried reserve when additional ordinary stock arrives.
  result = MaterialSupply(item: item, reserved: reserved, held: min(carried, reserved))
  if previous.item == item:
    result.held = min(result.held, previous.held + max(0, reserved - previous.reserved))

proc materialSlotReady*(stacks: openArray[MaterialStack], item: string, slot, held: int): bool =
  ## Confirm the exact ordinary slot and leave the retained quantity carried.
  var found = false
  var ordinary = 0
  for stack in stacks:
    if stack.item != item or not stack.plain or stack.count <= 0: continue
    ordinary += stack.count
    if stack.slot == slot: found = true
  found and ordinary > held
