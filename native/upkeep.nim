## Decide which homestead chores can use the supplies and structures actually observed.

import std/[options, strutils, tables]

type
  UpkeepObservations* = object
    logs*, logTarget*, plankTarget*, torchTarget*, seedTarget*, fuelTarget*: int
    carriedSeeds*, carriedStone*, carriedDirt*: int
    planks*, torches*, fuel*, charcoal*, storedSeeds*, cobblestone*, matureWheat*, emptyWheat*, upperCane*: Option[int]
    carriedSurplus*, wheatReserveMet*, caneReserveMet*, caneReady*, labelsDue*, foodStorageFull*: bool
    expandingFarm*, farmExpansionDue*, toolShortfall*, hasAxe*, hasHoe*, tradePrepared*, survivalShortfall*: bool
    replantSupplies*, maintenanceDue*, pendingTimber*, pendingQuarry*, furnaceNeeded*, furnaceKnown*: bool
    fuelShortfall*, smeltFurnaceKnown*: bool
    workshopStarted*, workshopComplete*, storageShedStarted*, storageShedComplete*, bulkStoreStarted*: bool
    bulkStoreComplete*, stoneStorageFull*, charcoalPending*, metalPending*, smeltProbe*, smeltable*: bool
    finishedMetal*, sortableDropOff*, hasDropOff*, roadPending*, recessRoad*, lightingDue*, capacityNeeded*: bool

const
  ChorePriority = ["finish_charcoal", "smelt_metals", "survival_supplies", "replant", "wood", "stone",
    "workshop", "tools", "farm", "planks", "torches", "fuel", "organize", "sort_drop_off", "drop_off",
    "labels", "storage_shed", "roads", "road_lights", "maintain_buildings", "trade_supplies", "wait"]
  UrgentChores = ["storage_capacity", "bulk_store", "harvest_cane", "expand_farm"]

proc caneWorkReady*(tick: int, retryAt: Option[int]): bool =
  ## A missing or rebased retry time must keep an owned batch eligible.
  let retry = retryAt.get(tick)
  retry <= tick or retry > tick + 1200

proc charcoalShortfall*(o: UpkeepObservations): int =
  ## Leave the furnace to its pending metal batch and keep an observed fuel floor.
  if o.fuel.isNone or o.charcoal.isNone or o.logs < 4 or o.metalPending: return
  if not (o.furnaceKnown or o.workshopComplete): return
  clamp(o.fuelTarget - o.fuel.get() - o.charcoal.get(), 0, 8)

proc foodReserveMet*(ordinary: Option[int], target, reserve: float64): bool =
  ## A loaded ordinary stack committed to another request cannot fill the upkeep reserve.
  target <= 0 or (ordinary.isSome and ordinary.get().float64 >= target + reserve)

proc availableChores*(o: UpkeepObservations): Table[string, bool] =
  ## Offer work that matches the current observations and existing owned batches.
  let seeds = o.storedSeeds.get(0) + o.carriedSeeds
  let boards = o.logs * 4 + o.planks.get(0)
  let availableFuel = o.fuel.get(0) + o.charcoal.get(0)
  template offer(name: string, condition: bool) =
    if condition: result[name] = true

  offer("organize", o.carriedSurplus)
  offer("harvest_cane", o.upperCane.get(0) > 0 and o.caneReady and not o.caneReserveMet)
  offer("labels", o.labelsDue)
  if o.matureWheat.isSome:
    offer("farm", (o.matureWheat.get() > 0 and not o.foodStorageFull and not o.wheatReserveMet) or
      (o.emptyWheat.get(0) > 0 and seeds > 0))
    offer("expand_farm", o.expandingFarm or (not o.foodStorageFull and not o.wheatReserveMet and
      o.farmExpansionDue and o.emptyWheat == some(0) and o.storedSeeds.isSome and seeds >= o.seedTarget + 11))

  offer("trade_supplies", o.tradePrepared)
  offer("survival_supplies", o.survivalShortfall)
  offer("tools", not o.hasAxe or not o.hasHoe or o.toolShortfall)
  offer("planks", o.planks.isSome and o.planks.get() < o.plankTarget and o.logs > 0)
  offer("torches", o.torches.isSome and o.torches.get() < o.torchTarget and
    (availableFuel > 0 or (o.logs > 0 and (o.furnaceKnown or o.cobblestone.get(0) >= 8))))
  offer("wood", o.logs < o.logTarget or o.pendingTimber)
  offer("replant", o.replantSupplies)
  offer("fuel", o.fuelShortfall)
  offer("maintain_buildings", o.maintenanceDue)
  offer("bulk_store", (o.bulkStoreStarted and not o.bulkStoreComplete) or
    (o.stoneStorageFull and not o.bulkStoreStarted and boards >= 120))
  offer("finish_charcoal", o.charcoalPending)
  offer("smelt_metals", o.metalPending or (o.smeltFurnaceKnown and (o.finishedMetal or o.smeltable or o.smeltProbe)))
  offer("sort_drop_off", o.sortableDropOff)
  offer("drop_off", o.storageShedComplete and not o.hasDropOff)
  offer("stone", o.pendingQuarry or (o.furnaceNeeded and o.cobblestone.get(0) + o.carriedStone < 8 and o.carriedDirt > 0))
  if not o.workshopComplete:
    offer("workshop", o.workshopStarted or boards >= 100)
  elif not o.storageShedComplete:
    offer("storage_shed", o.storageShedStarted or boards >= 100)
  offer("roads", o.recessRoad or (o.roadPending and o.logs * 4 + o.planks.get(0) > 0))
  offer("road_lights", o.lightingDue)
  offer("storage_capacity", o.capacityNeeded)

proc nextRoutineChore*(offered: Table[string, bool]): string =
  ## Prefer the first useful ordinary chore by the established priority.
  for chore in ChorePriority:
    if offered.getOrDefault(chore): return chore

proc nextUrgentChore*(offered: Table[string, bool], pendingTimber, expandingFarm: bool): string =
  ## Finish existing work first, then prefer time-sensitive ordinary upkeep.
  if pendingTimber and offered.getOrDefault("wood"): return "wood"
  if expandingFarm and offered.getOrDefault("expand_farm"): return "expand_farm"
  for chore in UrgentChores:
    if offered.getOrDefault(chore): return chore

proc resourceKey*(observation: string): string =
  ## Retain the same FNV-1a key and recognize keys already saved with a blocked chore.
  if observation.startsWith("snapshot:"):
    let fields = observation.split(':')
    if fields.len == 3 and fields[1].len > 0 and fields[1].allCharsInSet(Digits) and
        fields[2].len > 0 and fields[2].allCharsInSet(HexDigits): return observation
  var digest = 0xcbf29ce484222325'u64
  for byte in observation: digest = (digest xor byte.uint64) * 0x100000001b3'u64
  "snapshot:" & $observation.len & ":" & digest.toHex(16).toLowerAscii
