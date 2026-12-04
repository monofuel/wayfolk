## Account for carried and stored portions of an existing material reservation.

type
  MaterialSupply* = object
    item*: string
    reserved*, held*: int

proc materialSupply*(item: string, carried, reserved: int, previous: MaterialSupply): MaterialSupply =
  ## Keep the prior carried reserve when additional ordinary stock arrives.
  result = MaterialSupply(item: item, reserved: reserved, held: min(carried, reserved))
  if previous.item == item:
    result.held = min(result.held, previous.held + max(0, reserved - previous.reserved))
