## Project actual item entities and actor position into the shared pickup skill.

import
  std/[options, sets],
  ../[lua53, lua_fields, terrain_skills],
  pickup

proc feet(L: PState; index: cint): Feet =
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc luaPickupApproach(L: PState): cint {.cdecl.} =
  ## Filter the snapshotted item entities before ranking the positions in Nim.
  let
    source = if L.kind(5) == TTABLE: some(L.feet(5)) else: none(Feet)
    filterItems = L.kind(4) == TTABLE
    actor = L.feet(2)
  var
    drops: seq[Feet]
    index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.gettop()
    var wanted = true
    if filterItems:
      let item = L.textField(row, "item")
      discard L.getfield(4, item.cstring)
      wanted = L.toBool(-1)
      L.pop()
    if wanted: drops.add L.feet(row)
    L.pop()
    inc index
  L.pop()
  var unreachable: HashSet[string]
  if L.kind(6) == TTABLE:
    L.pushnil()
    while L.next(6) != 0:
      if L.toBool(-1): unreachable.incl L.toString(-2)
      L.pop()
  let selection = pickupApproach(drops, actor, L.boolField(2, "onGround"), L.toNumber(3), source, unreachable)
  L.pushRecord(selection.approach)
  L.pushbool(selection.observed)
  2

proc registerPickup*(L: PState) =
  ## Share item selection and reach decisions across the companion and client.
  L.register("nativePickupApproach", luaPickupApproach)
