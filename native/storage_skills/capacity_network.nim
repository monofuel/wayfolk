## Keep recorded storage work locations distinct from their verified overflow.

import
  std/[algorithm, options, sets, tables],
  ../storage_skills,
  ../structure_skills/building,
  ./drop_off

type
  StorageWorksite* = object
    id*, state*, purpose*, requestedKind*: string
    geometry*: Option[Footprint]
    planned*: bool

  StorageNetwork* = object
    sites*: seq[StorageWorksite]
    byId*: Table[string, StorageWorksite]
    links*: Table[string, string]

  StorageExpansionOrder* = object
    ids*: seq[string]
    group*: Option[string]

  CapacityObservation* = enum
    capacityKeep, capacityRecord, capacityClear

  CapacityRead* = object
    full*: Option[bool]
    sortable*: bool

  ReachedCapacity* = object
    available*, sortable*: bool
    reason*: string

  CapacityCategory* = object
    name*: string
    needed*, unresolved*: bool
    blockedAt*: Option[int64]

  CapacitySurveyBlock* = object
    tick*: int64
    reason*: string

  RankedWorksite = tuple[id: string, priority: int, distance: int64]

const StorageSurveyCooldownTicks = 6000'i64

proc active(site: StorageWorksite): bool =
  site.planned and site.state in ["complete", "existing"]

proc overflowSite*(site: StorageWorksite): bool =
  ## A known completed storage site can host a planned additional chest.
  site.active and (site.id == "storage_shed" or site.requestedKind == "storage" or
    site.purpose == "shared storage shed")

proc worksite*(network: StorageNetwork, x, z: int): string =
  ## Report the physical work location, independent of any overflow links.
  for site in network.sites:
    if site.geometry.isNone: continue
    let bounds = site.geometry.get()
    if x in bounds.x0..bounds.x1 and z in bounds.z0..bounds.z1: return site.id
  "unhoused"

proc ordinaryDepositWorksite*(network: StorageNetwork; category, item: string): string =
  ## Use the completed bulk store for building goods, with furnaces staying in the workshop.
  if category == "stone" and network.byId.getOrDefault("bulk_store").state == "complete" and item != "torch":
    if item == "furnace": "workshop" else: "bulk_store"
  else:
    ""

proc storagePool*(network: StorageNetwork, fromSite: string): string =
  ## Only a recorded chain of usable overflow sites can share capacity pressure.
  var current = fromSite
  var visited: HashSet[string]
  while current in network.links:
    if current in visited or current == "unhoused" or current notin network.byId:
      return fromSite
    visited.incl current
    let target = network.links[current]
    if target notin network.byId or not network.byId[target].overflowSite: return fromSite
    current = target
  current

proc mayLink*(network: StorageNetwork, origin, target: string): bool =
  ## A checked physical placement can attach the category to an existing overflow site.
  origin != "unhoused" and origin != target and origin in network.byId and
    target in network.byId and network.byId[target].overflowSite

proc capacityObservation*(full: Option[bool], pending, samePool: bool): CapacityObservation =
  ## Retain the original observed pressure until that worksite has capacity.
  if full.isSome:
    if full.get() and not pending: return capacityRecord
    if not full.get() and pending and samePool: return capacityClear
  capacityKeep

proc storageCapacity*(chest: ChestRoomRead, category: string, item: Option[string]): CapacityRead =
  ## Read room for the intended item without treating missing inventory as full.
  if chest.slots <= 0 or chest.stacks.len > chest.slots: return
  if category == "inbox":
    for stack in chest.stacks:
      if ordinaryDropOffCategory(stack.item, stack.custom == some(false), stack.slot.isSome) != "":
        return CapacityRead(full: some(false), sortable: true)
  if item.isNone: return CapacityRead(full: some(chest.stacks.len == chest.slots))
  let room = ordinaryChestRoom(chest.slots, chest.stacks, item.get())
  if room.isSome: result.full = some(not room.get())

proc reachedCapacity*(reached: bool, full: Option[bool], sortable: bool): ReachedCapacity =
  ## An unapproached or unread chest cannot clear an earlier capacity report.
  if not reached: return ReachedCapacity(reason: "cannot inspect storage capacity safely")
  if full.isNone: return ReachedCapacity(reason: "storage capacity observation is incomplete")
  if not full.get(): return ReachedCapacity(available: true, sortable: sortable)

proc capacitySurveyCooling*(blockedAt: Option[int64], tick: int64): bool =
  ## Retry once the elapsed time reaches the existing cooldown.
  blockedAt.isSome and blockedAt.get() <= tick and tick - blockedAt.get() < StorageSurveyCooldownTicks

proc pendingCapacityCategory*(active: CapacityCategory, planned, balancing: bool,
    categories: openArray[CapacityCategory], tick: int64): string =
  ## Resolve active placements first, otherwise pick the next eligible capacity category.
  if balancing: return "stone"
  if active.name != "" and (not planned or not capacitySurveyCooling(active.blockedAt, tick)):
    return active.name
  for category in categories:
    if category.needed and not category.unresolved and category.name != active.name and
        not capacitySurveyCooling(category.blockedAt, tick):
      return category.name
  active.name

proc expansionOrder*(network: StorageNetwork, source: Option[tuple[x, z: int]],
    nearX, nearZ: int): StorageExpansionOrder =
  ## Try the held local worksite before another existing storage site.
  if source.isSome:
    let at = source.get()
    result.group = some(network.storagePool(network.worksite(at.x, at.z)))
  let group = result.group.get("unhoused")
  var ranked: seq[RankedWorksite]
  for site in network.sites:
    if not site.active or site.geometry.isNone: continue
    let overflow = site.overflowSite
    if not overflow and site.id notin ["home", "workshop", "storage_shed", "bulk_store"]: continue
    let local = group == "unhoused" or network.storagePool(site.id) == group
    if not local and not overflow: continue
    let bounds = site.geometry.get()
    let dx = bounds.x0.int64 - nearX.int64
    let dz = bounds.z0.int64 - nearZ.int64
    ranked.add (site.id, ord(not local), dx * dx + dz * dz)
  ranked.sort(proc(a, b: RankedWorksite): int =
    result = cmp(a.priority, b.priority)
    if result == 0: result = cmp(a.distance, b.distance)
    if result == 0: result = cmp(a.id, b.id))
  for row in ranked: result.ids.add row.id
