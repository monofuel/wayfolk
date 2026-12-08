## Preserve starting ore, observed drops, and confirmed request quantities.

import
  std/[algorithm, options, tables],
  ../storage_skills,
  ../storage_skills/supply,
  ./access

type
  MineCounts* = Table[string, int]

  MiningStock* = object
    original*, preexisting*, mined*, stored*, lost*: MineCounts

  MiningDepositReceipt* = object
    id*, stored*: int
    item*: string

  MiningDeposit* = object
    payload*: MiningDepositReceipt
    slot*, count*: int

  MiningDeliveryBudget* = object
    count*, held*: int
    ordinary*: seq[MaterialStack]
    issue*: string

  MiningDrop* = object
    x*, z*: float
    item*: string
    count*: int

  MiningPickup* = object
    preexisting*: bool
    baseline*, totalBaseline*, expected*: MineCounts

  ExplicitMiningFace* = object of RootObj
    x*, y*, z*: int
    `block`*: string
    items*: seq[string]

  ExplicitMiningCarry* = object
    ordinary*, total*: MineCounts

  ExplicitMiningReceipt* = object of ExplicitMiningFace
    baseline*: MineCounts
    phase*, tool*: Option[string]
    totalBaseline*, expected*: Option[MineCounts]

  ExplicitMiningPreparation* = object
    active*: Option[ExplicitMiningReceipt]
    incidental*: Option[MineCounts]
    issue*: string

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

  PickupGroundState* = enum clearGround, remainingDrops, unobservedDrops

  ResourcePickup* = object
    harvested*: int
    reason*: string

  CarryDecision* = object
    mined*, lost*, missing*: MineCounts
    reason*: string

proc owed*(stock: MiningStock, item: string): int =
  ## A confirmed transfer satisfies mined stock once.
  stock.mined.getOrDefault(item) - stock.stored.getOrDefault(item)

proc pendingMiningDeliveries*(stock: MiningStock): seq[string] =
  ## Visit only the items whose confirmed mined quantity still needs delivery.
  for item in stock.mined.keys:
    if stock.owed(item) > 0: result.add item
  result.sort()

proc miningDeliveryBudget*(stock: MiningStock, item: string, reserved: int,
    observed: openArray[ObservedStockSlot]): MiningDeliveryBudget =
  ## Limit each movement to owed ordinary items above both retained-stock floors.
  let ordinary = selectOrdinaryInventory(observed)
  if not ordinary.complete:
    result.issue = "carried mining metadata is unavailable"
    return
  let old = stock.original.getOrDefault(item) + stock.preexisting.getOrDefault(item)
  result.held = max(old, reserved)
  result.count = min(stock.owed(item), ordinary.total - result.held)
  if result.count <= 0:
    result.issue = if ordinary.total == 0: "the mined stock is no longer in ordinary carried inventory"
      else: "the remaining carried stock is reserved or predates this mining request"
    return
  for row in ordinary.rows:
    result.ordinary.add MaterialStack(item: row.item, slot: row.slot.get(), count: row.count.get(), plain: true)

proc planMiningDeposit*(stock: MiningStock, item: string, request: int, budget: MiningDeliveryBudget): Option[MiningDeposit] =
  ## Bind the exact observed slot and movement amount to the current delivered baseline.
  let slot = ordinaryDepositSlot(budget.ordinary, item, budget.count, budget.held)
  if slot.isNone: return
  let selected = slot.get()
  some(MiningDeposit(slot: selected.slot, count: selected.count,
    payload: MiningDepositReceipt(id: request, item: item, stored: stock.stored.getOrDefault(item))))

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

proc observeExplicitMiningCarry*(items: openArray[string],
    stacks: openArray[ObservedStockSlot]): Option[ExplicitMiningCarry] =
  ## Count ordinary and total matching stacks from the same carried observation.
  var carry: ExplicitMiningCarry
  for item in items:
    carry.ordinary[item] = 0
    carry.total[item] = 0
  for stack in stacks:
    if stack.item notin carry.total: continue
    if stack.count.isNone or stack.custom.isNone: return
    let count = stack.count.get()
    carry.total[stack.item] += count
    if not stack.custom.get(): carry.ordinary[stack.item] += count
  some(carry)

proc prepareExplicitMiningReceipt*(stock: MiningStock, face: ExplicitMiningFace, carry: ExplicitMiningCarry,
    ground: MineCounts, complete: bool, tool: Option[string]): ExplicitMiningPreparation =
  ## Stage old drops or a new swing, preserving the on-disk fields and their independent baselines.
  if not complete:
    result.issue = "the nearby dropped-item observation is incomplete"
    return
  for item in face.items:
    if item notin carry.ordinary or item notin carry.total:
      result.issue = "carried mining metadata is unavailable"
      return
  var receipt = ExplicitMiningReceipt(x: face.x, y: face.y, z: face.z, `block`: face.block, items: face.items,
    baseline: carry.ordinary)
  if tool.isNone:
    if ground.len == 0: return
    receipt.phase = some("preexisting")
    receipt.totalBaseline = some(carry.total)
    receipt.expected = some(ground)
  else:
    if ground.len > 0:
      result.issue = "old matching ore is still on the ground before mining"
      return
    let incidental = accountIncidentalStock(stock, carry.ordinary)
    if incidental.reason != "":
      result.issue = incidental.reason
      return
    result.incidental = some(incidental.quantities)
    receipt.tool = tool
  result.active = some(receipt)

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

proc pickupGroundState*(ground: MineCounts, complete: bool): PickupGroundState =
  ## A matching loose item is positive evidence even in an incomplete view.
  if ground.len > 0: remainingDrops
  elif not complete: unobservedDrops
  else: clearGround

proc confirmResourcePickup*(before, carried: Option[int]; ground: MineCounts;
    complete: bool; harvested: int): ResourcePickup =
  ## Advance a retained extraction only once its ordinary carried gain is observed.
  result.harvested = harvested
  case pickupGroundState(ground, complete)
  of remainingDrops: result.reason = "Some of the requested drops are still at the last cut."
  of unobservedDrops: result.reason = "I couldn't check for the drops at the last cut."
  of clearGround:
    if before.isSome and carried.isSome and carried.get() > before.get():
      result.harvested += carried.get() - before.get()
    else:
      result.reason = "The last mined drop has not reached ordinary inventory."

proc settleMiningPickup*(receipt: MiningPickup, ordinary, total, ground, previous: MineCounts,
    complete: bool): PickupDecision =
  ## Confirm the carried gain and prior stock before granting mined or old-stock credit.
  for item, have in ordinary:
    let change = have - receipt.baseline.getOrDefault(item)
    if change > 0: result.gained[item] = change
  case pickupGroundState(ground, complete)
  of remainingDrops:
    result.reason = if receipt.preexisting: "pre-existing drops remain on the ground"
      else: "mined drops remain on the ground"
    return
  of unobservedDrops:
    result.reason = "the nearby dropped-item observation is incomplete"
    return
  of clearGround: discard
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

proc resourceCutIssue*(state: AccessCutState, confirmedUse: bool): string =
  ## Require an open face and one observed ordinary tool use before pickup.
  case state
  of accessCutUnobserved: "the retained mining block is unavailable"
  of accessCutIntact: "the retained mining block has not opened"
  of accessCutChanged: "the retained mining block changed before its break was confirmed"
  of accessCutOpen:
    if confirmedUse: ""
    else: "the missing block has no confirmed tool-use receipt; preserving the request without claiming extraction"

proc miningCutState*(original, observed: string): AccessCutState =
  ## A void observation cannot prove a previously loaded ore face opened.
  if observed == "void_air": accessCutUnobserved
  else: accessCutState(original, observed)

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
