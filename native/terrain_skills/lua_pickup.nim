## Project actual item entities and actor position into the shared pickup skill.

import
  std/[options, sets, strutils],
  ../[lua53, lua_fields, terrain_skills],
  pickup

proc feet(L: PState; index: cint): Feet =
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc observedDrops(L: PState; rows, wantedItems: cint): seq[Feet] =
  ## Match the item before using an entity's position for pickup decisions.
  let filterItems = L.kind(wantedItems) == TTABLE
  var index = 1
  while L.geti(rows, index) == TTABLE:
    let row = L.gettop()
    var wanted = true
    if filterItems:
      let item = L.textField(row, "item")
      discard L.getfield(wantedItems, item.cstring)
      wanted = L.toBool(-1)
      L.pop()
    if wanted: result.add L.feet(row)
    L.pop()
    inc index
  L.pop()

proc readSelection(L: PState): PickupSelection =
  ## Filter the snapshot before ranking the positions in Nim.
  let
    source = if L.kind(5) == TTABLE: some(L.feet(5)) else: none(Feet)
    actor = L.feet(2)
    drops = L.observedDrops(1, 4)
    contact = if L.kind(7) == TTABLE: some(L.feet(7)) else: none(Feet)
  var unreachable: HashSet[string]
  if L.kind(6) == TTABLE:
    L.pushnil()
    while L.next(6) != 0:
      if L.toBool(-1): unreachable.incl L.toString(-2)
      L.pop()
  pickupApproach(drops, actor, L.boolField(2, "onGround"), L.toNumber(3), source, unreachable, contact)

proc luaPickupApproach(L: PState): cint {.cdecl.} =
  let selection = L.readSelection()
  L.pushRecord(selection.approach)
  L.pushbool(selection.observed)
  L.pushRecord(selection.stalledCell)
  3

proc luaPickupStep(L: PState): cint {.cdecl.} =
  ## Return a move, scoped re-observation, or authoritative terminal result.
  L.pushRecord(pickupStep(L.readSelection(), L.toBool(8), L.toBool(9)))
  1

proc luaPickupMotion(L: PState): cint {.cdecl.} =
  let mode = parseEnum[PickupMode](L.textField(1, "mode"))
  discard L.getfield(1, "drop")
  let drop = L.feet(L.gettop())
  L.pop()
  L.pushRecord(pickupMotion(PickupApproach(drop: drop, mode: mode), L.toBool(2)))
  1

proc pickupStance(L: PState): Option[PickupMotion] =
  ## Match real scoped drops to the supported cell supplied by the caller.
  let drops = L.observedDrops(1, 3)
  pickupStanceMotion(drops, L.feet(2), L.feet(4), L.toNumber(5))

proc luaPickupInReach(L: PState): cint {.cdecl.} =
  ## Expose the same pickup range check to existing Lua callers.
  L.pushbool(L.pickupStance().isSome)
  1

proc luaPickupStance(L: PState): cint {.cdecl.} =
  ## Supply the movement target for the alternate pickup approach.
  L.pushRecord(L.pickupStance())
  1

proc luaPickupStanceReached(L: PState): cint {.cdecl.} =
  ## Check the actor's fresh observed grounding after moving to a planned stance.
  L.pushbool(pickupStanceReached(L.feet(1), L.feet(2), L.boolField(1, "onGround")))
  1

proc registerPickup*(L: PState) =
  ## Share item selection and reach decisions across the companion and client.
  L.register("nativePickupApproach", luaPickupApproach)
  L.register("nativePickupStep", luaPickupStep)
  L.register("nativePickupMotion", luaPickupMotion)
  L.register("nativePickupInReach", luaPickupInReach)
  L.register("nativePickupStance", luaPickupStance)
  L.register("nativePickupStanceReached", luaPickupStanceReached)
