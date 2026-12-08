## Present recorded settlement places and their actual completion evidence.

import
  std/[json, options, tables],
  jsony,
  ../[wire_fields, work_requests],
  ./[host_version, lua_lists, request_wire]

type
  ObservedPoint = object
    x, y, z: Option[int]

  StorageAnchor = object
    x, y, z: Option[int]
    storageId, label, purpose: Option[string]

  DropOff = object
    x, x2, y, z: Option[int]
    state: Option[string]

  FarmFootprint = object
    x0, x1, z0, z1, floorY, torchX, torchZ: Option[int]

  BuildingPlan = object
    material, planks: Option[string]

  SavedBuilding = object
    purpose, state: Option[string]
    entrance: Option[ObservedPoint]
    plan: Option[BuildingPlan]

  SavedRoad = object
    destination, state: Option[string]
    width: Option[int]

  Settlement = object
    buildings: OrderedTable[string, SavedBuilding]
    roads: OrderedTable[string, SavedRoad]

  SavedRequest = object
    id, count: Option[int]
    kind, recipient: string
    buildingId, material, status, error: Option[string]
    source: Option[RequestSource]
    chestPlan: Option[ChestPlan]

  SettlementMemory = object
    settlement: Option[Settlement]
    storage: Option[OrderedTable[string, LuaList[StorageAnchor]]]
    shared_storage: Option[LuaList[StorageAnchor]]
    drop_off: Option[DropOff]
    farm: Option[FarmFootprint]
    requests: LuaList[SavedRequest]

  Building = object
    id: string
    purpose, state, shell_material: Option[string]
    entrance: Option[ObservedPoint]

  Road = object
    id: string
    destination, state: Option[string]
    width: Option[int]

  RequestedBuilding = object
    request_id: Option[int]
    kind: string
    building_id, requested_material, status, registered_state, blocker: Option[string]
    finished: bool
    requested_text: string

  ChestPlacement = object
    request_id: Option[int]
    status, blocker: Option[string]
    requested_chests: Option[int]
    placed_chest_blocks: Option[seq[ObservedPoint]]
    verified_container_slots: Option[seq[int]]
    requested_text: string

  SettlementRead* = object
    ok: bool
    minecraft_version: string
    observed_at_tick: int64
    buildings: seq[Building]
    roads: seq[Road]
    requested_buildings: seq[RequestedBuilding]
    requested_chest_placements: seq[ChestPlacement]
    storage: Option[OrderedTable[string, LuaList[StorageAnchor]]]
    shared_storage: Option[LuaList[StorageAnchor]]
    drop_off: Option[DropOff]
    farm: Option[FarmFootprint]

proc dumpHook(text: var string, point: ObservedPoint) =
  ## Only include coordinates a recorded contact supplied.
  text.dumpPresent(point)

proc dumpHook(text: var string, anchor: StorageAnchor) =
  ## Preserve the descriptive fields of an observed storage location.
  text.dumpPresent(anchor)

proc dumpHook(text: var string, dropOff: DropOff) =
  ## Preserve unfinished as well as completed drop-off plans.
  text.dumpPresent(dropOff)

proc dumpHook(text: var string, farm: FarmFootprint) =
  ## A recorded torch position is optional for an existing farm.
  text.dumpPresent(farm)

proc dumpHook*(text: var string, read: SettlementRead) =
  ## Keep the nulls and optional fields from the established settlement response.
  text.dumpPresent(read, ["storage", "shared_storage", "drop_off", "farm"])

proc settlementRead*(memory: JsonNode, recipient: string): SettlementRead =
  ## Decode fixed saved fields and keep unfinished requests separate from completed places.
  let memo = fromJson($memory, SettlementMemory)
  let settlement = memo.settlement.get(Settlement())
  result = SettlementRead(ok: true, minecraft_version: minecraftVersion(), storage: memo.storage,
    shared_storage: memo.shared_storage, drop_off: memo.drop_off, farm: memo.farm)
  for id, saved in settlement.buildings:
    let plan = saved.plan.get(BuildingPlan())
    let built = saved.state.get("") in ["shell", "complete"]
    let material = if plan.material.isSome: plan.material else: plan.planks
    result.buildings.add Building(id: id, purpose: saved.purpose, state: saved.state,
      shell_material: (if built: material else: none(string)), entrance: saved.entrance)
  for id, saved in settlement.roads:
    result.roads.add Road(id: id, destination: saved.destination, state: saved.state, width: saved.width)
  let orders = seq[SavedRequest](memo.requests)
  for i in countdown(orders.high, 0):
    let order = orders[i]
    if order.recipient != "" and order.recipient != recipient: continue
    let text = order.source.get(RequestSource()).text.get("")
    let description = if text.len > 160: text[^160..^1] else: text
    let finished = order.status.get("") == "done"
    if order.kind in ["house_building", "storage_building", "farm_building"] and result.requested_buildings.len < 8:
      let registered = settlement.buildings.getOrDefault(order.buildingId.get("")).state
      result.requested_buildings.add RequestedBuilding(request_id: order.id, kind: order.kind,
        building_id: order.buildingId, requested_material: order.material, status: order.status,
        finished: finished, registered_state: registered, blocker: order.error, requested_text: description)
    elif order.kind == "place_chests" and result.requested_chest_placements.len < 8:
      let cells = order.chestPlan.get(ChestPlan()).cells
      var
        blocks: Option[seq[ObservedPoint]]
        capacities: Option[seq[int]]
      if cells.isSome:
        var placed: seq[ObservedPoint]
        for chest in seq[PlacedChest](cells.get()):
          if chest.placed.get(false): placed.add ObservedPoint(x: chest.x, y: chest.y, z: chest.z)
        blocks = some(placed)
      let count = order.count.get(0)
      if finished and count > 0:
        var slots: seq[int]
        for current in countup(1, count, 2):
          slots.add(if current == count: 27 else: 54)
        capacities = some(slots)
      result.requested_chest_placements.add ChestPlacement(request_id: order.id,
        status: order.status, requested_chests: order.count, placed_chest_blocks: blocks,
        verified_container_slots: capacities, blocker: order.error, requested_text: description)

proc settlementAnswer*(read: SettlementRead, tick: int64): SettlementRead =
  ## Set the observed tick on the recorded settlement state.
  result = read
  result.observed_at_tick = tick
