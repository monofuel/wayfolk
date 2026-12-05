## The fixed block-action protocol shared by the host and client bridges.

import
  std/[options, strutils],
  jsony,
  ../[lua53, lua_values, wire_fields],
  ../structure_skills/portals,
  query_payloads

type
  BlockAction = enum
    openDoor, setGate, transfer, harvest, sign, inspect, ignitePortal, placeOrdinaryBlock

  GatePeer = object
    x, y, z: int64
    `block`: string

  FoodStack = object
    `block`, storageId: string
    count, maxCount: int64
    restore: bool

  PlacementUse = object
    item, replaces: string
    slot, held: int64

  BlockInteraction* = object
    x, y, z: int64
    case action: BlockAction
    of setGate:
      `block`: string
      open: bool
      closedPeers: Option[seq[GatePeer]]
    of transfer:
      item, direction: string
      count: int64
      slot, fromSlot, toSlot: Option[int64]
      requirePlain: Option[bool]
      exactStack: Option[FoodStack]
    of sign: lines: seq[string]
    of ignitePortal:
      ignitionSlot, toolDamage, toolMaxDamage: int64
      frame: seq[PortalPoint]
    of placeOrdinaryBlock:
      placement: PlacementUse
    of openDoor, harvest, inspect: discard

  PendingMotion = object
    waiting: bool

  CustodyPoint = object
    x, y, z: Option[int64]

  CustodyPayload = object
    exactStack: Option[FoodStack]

  FoodCustody = object
    schema, count: Option[int64]
    handler, item, direction: string
    target: CustodyPoint
    payload: CustodyPayload
    slot, fromSlot: Option[int64]
    requirePlain: Option[bool]
    exactMoved: PendingMotion

proc dumpHook*(wire: var string, action: BlockInteraction) =
  ## Emit the existing flat action envelope and exactly its applicable fields.
  wire.dumpPresent(action)

const FoodStackFields = ["block", "storageId", "count", "maxCount", "restore"]

proc renameHook(stack: var FoodStack, key: var string) =
  ## Do not drop an unknown field from the exact custody comparison.
  if key notin FoodStackFields: raise newException(ValueError, "unknown exact food stack field: " & key)

proc parseHook(wire: string, offset: var int, motion: var PendingMotion) =
  ## Only the pending boolean false can permit the first exact transfer attempt.
  wire.eatSpace(offset)
  if offset < wire.len and wire[offset] in {'f', 't'}:
    var moved: bool
    wire.parseHook(offset, moved)
    motion.waiting = not moved
  else:
    wire.skipValue(offset)

proc requiredBool(L: PState, table: cint, key: cstring): bool =
  ## Read a required action flag without coercing an absent or string value.
  let value = L.optionalBool(table, key)
  if value.isNone: raise newException(ValueError, "missing boolean field: " & $key)
  value.get()

proc arrayLength(L: PState, array: cint): int =
  ## Validate all table keys before consuming an ordered action list.
  let top = L.gettop()
  defer: L.settop(top)
  var highest = 0
  L.pushnil()
  while L.next(array) != 0:
    if L.kind(-2) != TNUMBER: raise newException(ValueError, "action list must use numeric indices")
    let index = L.toInt(-2).int
    if index < 1: raise newException(ValueError, "action list indices must start at one")
    inc result
    highest = max(highest, index)
    L.pop()
  if highest != result: raise newException(ValueError, "action list has missing entries")

proc readInteraction*(L: PState): BlockInteraction =
  ## Decode one actual-world or client action without making a game side effect.
  if L.kind(1) != TTABLE: raise newException(ValueError, "world interaction must be an object")
  let top = L.gettop()
  defer: L.settop(top)
  let command = L.stringField(1, "action")
  let action = parseEnum[BlockAction](command)
  if $action != command: raise newException(ValueError, "unknown world interaction")
  result = BlockInteraction(action: action, x: L.requiredInt(1, "x"),
    y: L.requiredInt(1, "y"), z: L.requiredInt(1, "z"))
  let exactKind = L.getfield(1, "exactStack")
  if exactKind != TNIL and action != transfer:
    raise newException(ValueError, "exact food transfers require a compatible pending custody receipt")
  case action
  of transfer:
    if exactKind == TTABLE:
      let data = L.absIndex(-1)
      L.pushnil()
      while L.next(data) != 0:
        if L.kind(-2) != TSTRING or L.toString(-2) notin FoodStackFields:
          raise newException(ValueError, "unknown exact food stack field")
        L.pop()
      result.exactStack = some(FoodStack(`block`: L.stringField(data, "block"),
        storageId: L.stringField(data, "storageId"), count: L.requiredInt(data, "count"),
        maxCount: L.requiredInt(data, "maxCount"), restore: L.requiredBool(data, "restore")))
    elif exactKind != TNIL:
      raise newException(ValueError, "exact food transfer stack must be an object")
    L.pop()
    result.item = L.stringField(1, "item")
    result.direction = L.stringField(1, "direction")
    result.count = L.requiredInt(1, "count")
    result.slot = L.optionalInt(1, "slot")
    result.fromSlot = L.optionalInt(1, "fromSlot")
    result.toSlot = L.optionalInt(1, "toSlot")
    result.requirePlain = L.optionalBool(1, "requirePlain")
  of setGate:
    L.pop()
    result.`block` = L.stringField(1, "block")
    result.open = L.requiredBool(1, "open")
    let kind = L.getfield(1, "closedPeers")
    if kind == TTABLE:
      let array = L.absIndex(-1)
      var peers: seq[GatePeer]
      for i in 1..L.arrayLength(array):
        if L.geti(array, i) != TTABLE: raise newException(ValueError, "gate peers must be block observations")
        let peer = L.absIndex(-1)
        peers.add GatePeer(x: L.requiredInt(peer, "x"), y: L.requiredInt(peer, "y"),
          z: L.requiredInt(peer, "z"), `block`: L.stringField(peer, "block"))
        L.pop()
      result.closedPeers = some(peers)
    elif kind != TNIL:
      raise newException(ValueError, "gate peers must be an array")
  of sign:
    L.pop()
    if L.getfield(1, "lines") != TTABLE: raise newException(ValueError, "sign lines must be an array")
    let array = L.absIndex(-1)
    for i in 1..L.arrayLength(array):
      if L.geti(array, i) != TSTRING: raise newException(ValueError, "sign lines must be text")
      result.lines.add L.toString(-1)
      L.pop()
  of ignitePortal:
    L.pop()
    result.ignitionSlot = L.requiredInt(1, "ignitionSlot")
    result.toolDamage = L.requiredInt(1, "toolDamage")
    result.toolMaxDamage = L.requiredInt(1, "toolMaxDamage")
    if L.getfield(1, "frame") != TTABLE: raise newException(ValueError, "ignition requires the recorded frame")
    let frame = L.absIndex(-1)
    if L.arrayLength(frame) != 14: raise newException(ValueError, "ignition requires fourteen frame cells")
    for i in 1..14:
      if L.geti(frame, i) != TTABLE: raise newException(ValueError, "expected a frame cell")
      let point = L.absIndex(-1)
      result.frame.add PortalPoint(x: L.requiredInt(point, "x").int, y: L.requiredInt(point, "y").int,
        z: L.requiredInt(point, "z").int)
      L.pop()
  of placeOrdinaryBlock:
    L.pop()
    if L.getfield(1, "placement") != TTABLE:
      raise newException(ValueError, "placement needs the observed cell and selected material")
    let placement = L.absIndex(-1)
    result.placement = PlacementUse(item: L.stringField(placement, "item"),
      replaces: L.stringField(placement, "replaces"), slot: L.requiredInt(placement, "slot"),
      held: L.requiredInt(placement, "held"))
    if result.placement.slot notin 0'i64..8'i64 or result.placement.held < 0:
      raise newException(ValueError, "invalid placement slot or retained quantity")
  of openDoor, harvest, inspect: discard

proc isExactTransfer*(action: BlockInteraction): bool =
  ## Distinguish guarded custody transfers from ordinary interactions.
  action.action == transfer and action.exactStack.isSome

proc checkExactCustody*(action: BlockInteraction, saved: string) =
  ## Require the pending original item, quantity, slots and target before dispatch.
  let receipt = fromJson(saved, FoodCustody)
  if receipt.handler != "food_consolidation" or receipt.schema != some(1'i64) or
      not receipt.exactMoved.waiting or action.exactStack != receipt.payload.exactStack:
    raise newException(ValueError, "exact food transfers require a compatible pending custody receipt")
  if action.item != receipt.item or action.direction != receipt.direction or
      some(action.count) != receipt.count or action.slot != receipt.slot or
      action.fromSlot != receipt.fromSlot or action.requirePlain != receipt.requirePlain:
    raise newException(ValueError, "exact food transfer disagrees with its custody receipt")
  if some(action.x) != receipt.target.x or some(action.y) != receipt.target.y or some(action.z) != receipt.target.z:
    raise newException(ValueError, "exact food transfer disagrees with its custody target")
