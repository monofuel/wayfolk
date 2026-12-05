## Preserve starting ore, observed drops, and confirmed request quantities.

import
  std/[algorithm, options, tables]

type
  MineCounts* = Table[string, int]

  MiningStock* = object
    original*, preexisting*, mined*, stored*, lost*: MineCounts

  MiningDrop* = object
    x*, z*: float
    item*: string
    count*: int

  MiningPickup* = object
    preexisting*: bool
    baseline*, totalBaseline*, expected*: MineCounts

  MiningPickupWork* = enum
    pickupUnknown, pickupUncut, pickupOld, pickupConfirmCut, pickupRecordedCut

  MinedCell* = object
    x*, y*, z*: int
    `block`*: string
    tool*: Option[string]
    gained*: MineCounts

  MiningPickupUpdate* = object
    reason*: string
    quantities*: MineCounts
    cut*: Option[MinedCell]
    minedBlocks*: int
    retireOldest*: bool

  PickupDecision* = object
    gained*, quantities*: MineCounts
    reason*: string

  CarryDecision* = object
    mined*, lost*, missing*: MineCounts
    reason*: string

proc owed*(stock: MiningStock, item: string): int =
  ## A confirmed transfer satisfies mined stock once.
  stock.mined.getOrDefault(item) - stock.stored.getOrDefault(item)

proc accountStartingStock*(stock: MiningStock, ordinary: MineCounts): MineCounts =
  ## Preserve every old starting baseline, including an explicitly recorded zero.
  result = stock.original
  for item, count in ordinary:
    if item notin result:
      result[item] = max(0, count - stock.owed(item) - stock.preexisting.getOrDefault(item))

proc accountIncidentalStock*(stock: MiningStock, ordinary: MineCounts): PickupDecision =
  ## New inventory before a swing is old stock; a missing baseline is a real blocker.
  result.quantities = stock.preexisting
  for item, count in ordinary:
    let accounted = stock.original.getOrDefault(item) + stock.preexisting.getOrDefault(item) + stock.owed(item)
    if count < accounted:
      result.reason = "the mining stock changed during the approach"
      return
    result.quantities[item] = stock.preexisting.getOrDefault(item) + count - accounted

proc reconcileMiningCarry*(stock: MiningStock, ordinary: MineCounts): CarryDecision =
  ## Undo only untransferred credit for observed missing mined items.
  result.mined = stock.mined
  result.lost = stock.lost
  var items: seq[string]
  for item in stock.mined.keys: items.add item
  items.sort()
  for item in items:
    if item notin ordinary:
      result.reason = "carried mining metadata is unavailable"
      return
    let
      old = stock.original.getOrDefault(item) + stock.preexisting.getOrDefault(item)
      carried = ordinary[item]
    if carried < old:
      result.reason = "starting or pre-existing ore is no longer carried"
      return
    let missing = stock.owed(item) - (carried - old)
    if missing > 0:
      result.missing[item] = missing
      result.lost.mgetOrPut(item, 0) += missing
      result.mined[item] = stock.mined[item] - missing

proc nearbyMiningDrops*(x, z: int, wanted: Table[string, bool], drops: openArray[MiningDrop]): MineCounts =
  ## Count only matching observed items near the saved ore cell.
  for drop in drops:
    let
      dx = drop.x - x.float - 0.5
      dz = drop.z - z.float - 0.5
    if wanted.getOrDefault(drop.item) and dx * dx + dz * dz <= 16:
      result.mgetOrPut(drop.item, 0) += drop.count

proc settleMiningPickup*(receipt: MiningPickup, ordinary, total, ground, previous: MineCounts,
    complete: bool): PickupDecision =
  ## Confirm the carried gain and prior stock before granting mined or old-stock credit.
  for item, have in ordinary:
    let change = have - receipt.baseline.getOrDefault(item)
    if change > 0: result.gained[item] = change
  if ground.len > 0:
    result.reason = if receipt.preexisting: "pre-existing drops remain on the ground"
      else: "mined drops remain on the ground"
    return
  if not complete:
    result.reason = "the nearby dropped-item observation is incomplete"
    return
  if receipt.preexisting:
    for item, expected in receipt.expected:
      if total.getOrDefault(item) - receipt.totalBaseline.getOrDefault(item) < expected:
        result.reason = "the pre-existing ground stock has not all been confirmed in inventory"
        return
  elif result.gained.len == 0:
    result.reason = "the ore was broken but its drops have not been recovered"
    return
  result.quantities = previous
  for item, gained in result.gained: result.quantities.mgetOrPut(item, 0) += gained

proc miningPickupWork*(preexisting, recordedBreak: bool, expected: string,
    observed: Option[string]): MiningPickupWork =
  ## Distinguish old stock, an unstarted swing, and a cut whose pickup is still pending.
  if observed.isNone: pickupUnknown
  elif preexisting: pickupOld
  elif recordedBreak: pickupRecordedCut
  elif observed.get() == expected: pickupUncut
  else: pickupConfirmCut

proc miningPickupUpdate*(receipt: MiningPickup, ordinary, total, ground, previous: MineCounts,
    complete: bool, target: MinedCell, minedBlocks, recordedCells: int): MiningPickupUpdate =
  ## Publish one ledger update only after the shared pickup check confirms the physical result.
  let settled = settleMiningPickup(receipt, ordinary, total, ground, previous, complete)
  result.reason = settled.reason
  if result.reason != "": return
  result.quantities = settled.quantities
  if receipt.preexisting: return
  var cut = target
  cut.gained = settled.gained
  result.cut = some(cut)
  result.minedBlocks = minedBlocks + 1
  result.retireOldest = recordedCells >= 64
