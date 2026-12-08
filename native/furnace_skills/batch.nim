## Check the physical stacks and confirmed transfers of an owned smelting batch.

import
  std/[options, strformat, tables],
  ../crafting_skills,
  ../crafting_skills/stations,
  ../observations/queries

type
  FurnaceBatch* = object
    input*, output*, fuel*: string
    inputRemaining*, remaining*, fuelCount*, fuelRemaining*, collected*: int

  FurnaceStack* = object
    item*: string
    slot*, count*: int
    ordinary*: bool

  FieldFurnaceRead* = object
    fuelIndex*: Option[int]
    problem*: string

  FieldFurnaceReceipt* = object
    finished*: int
    reserves*: Table[string, int]

  FurnaceTransfer* = object
    operation*, item*, direction*: string
    field*: bool
    remaining*, inputRemaining*, fuelRemaining*, collected*, delivered*: int

  FurnaceTransferPatch* = object
    remaining*, inputRemaining*, fuelRemaining*, collected*: Option[int]
    requestDelivered*: Option[int]
    recordDestination*: bool
    problem*: string

  RequestedSmeltStep* = object
    ok*, nextBatch*: bool
    issue*: Option[string]

  RequestedSmeltReceipt* = object
    ok*: bool
    issue*: Option[string]
    notice*: string

const SmeltBatchCapacity* = 8

proc smeltBatchLimit*(limit: Option[int]): Option[int] =
  ## Apply the furnace batch size without imposing it on the whole request.
  let count = limit.get(SmeltBatchCapacity)
  if count in 1..SmeltBatchCapacity: some(count) else: none(int)

proc requestedSmeltBatch*(count: Option[int], delivered: int, pending: bool): int =
  ## A retained batch may still need to finish its receipt after the last deposit.
  if count.isNone: return SmeltBatchCapacity
  let remaining = count.get() - delivered
  if remaining > 0: min(SmeltBatchCapacity, remaining)
  elif pending: 1
  else: 0

proc requestedSmeltStep*(counted, ok: bool, batches: Option[int], blocker: Option[string]): RequestedSmeltStep =
  ## An empty supply settles a request for available stock, while a counted order retains its shortfall.
  if not ok: return RequestedSmeltStep(issue: blocker)
  if batches.isNone or batches.get() < 0:
    return RequestedSmeltStep(issue: some("the current furnace batch has no confirmed result"))
  if batches.get() > 0:
    return RequestedSmeltStep(nextBatch: true, issue: some("more supplied iron remains for the next trip"))
  if counted:
    return RequestedSmeltStep(issue: some("I couldn't find more ordinary raw iron or iron ore in carried or loaded chest stock"))
  RequestedSmeltStep(ok: true)

proc requestedSmeltReceipt*(ok: bool, delivered: int, destination: Option[BlockPosition],
    blocker: Option[string]): RequestedSmeltReceipt =
  ## Finish from the stored delivery coordinates, never a guessed replacement chest.
  result.ok = ok
  if ok:
    if delivered <= 0:
      result.notice = "I couldn't find ordinary raw iron or iron ore in carried or loaded chest stock."
      return
    if destination.isSome:
      let chest = destination.get()
      result.notice = "I smelted " & quantityLabel("iron_ingot", delivered) & ". They're in the chest at " &
        $chest.x & ", " & $chest.y & ", " & $chest.z & "."
      return
    result.ok = false
    result.issue = some("the delivered iron has no saved chest position")
  else:
    result.issue = blocker
  result.notice = "the iron order is unfinished. " & result.issue.get("I couldn't verify the current batch.")

proc heldSmeltingStock*(batch: FurnaceBatch, item: string): int =
  ## Keep remaining inputs and confirmed output committed to the original batch.
  if item == batch.input: result += batch.inputRemaining
  if item == batch.fuel: result += batch.fuelRemaining
  if item == batch.output: result += batch.collected

proc heldWorkshopStock*(batch: FurnaceBatch, item: string): int =
  ## Workshop receipts give minimum retained stock by role; overlapping floors share stock.
  if item == batch.input: result = max(result, batch.inputRemaining)
  if item == batch.fuel: result = max(result, batch.fuelRemaining)
  if item == batch.output: result = max(result, batch.collected)

proc fieldFurnaceReady*(site, installed, previous: Option[BlockPosition]; floor, observedFloor: Option[string];
    blockName: string; slots: Option[int]; burnTicks: int): bool =
  ## Start only at the installed dry station with a verified empty inventory.
  site.isSome and installed == site and floor.isSome and observedFloor == floor and
    blockName == "furnace" and slots == some(0) and (burnTicks <= 0 or previous == site)

proc fieldFurnaceReceipt*(batch: FurnaceBatch; owner, request: Option[int]; batchSite, site: Option[BlockPosition];
    item: string; prior: Table[string, int]): Option[FieldFurnaceReceipt] =
  ## Release only the output actually collected from the request's retained furnace.
  if owner.isNone or owner != request or site.isNone or batchSite != site or item == "" or
      batch.output != item or batch.remaining != 0 or batch.collected <= 0:
    return
  some(FieldFurnaceReceipt(finished: batch.collected,
    reserves: stationReserves(prior, {item: batch.collected}.toTable)))

proc readFieldFurnace*(batch: FurnaceBatch, stacks: openArray[FurnaceStack]): FieldFurnaceRead =
  ## A keyed furnace may contain only the expected ordinary input, fuel and output.
  var live = 0
  for index, stack in stacks:
    if not stack.ordinary:
      return FieldFurnaceRead(problem: "the field furnace contains protected or unverified items")
    if (stack.slot == 0 and stack.item == batch.input) or (stack.slot == 2 and stack.item == batch.output):
      live += stack.count
    elif stack.slot == 1 and stack.item == batch.fuel and stack.count <= batch.fuelCount - batch.fuelRemaining:
      result.fuelIndex = some(index + 1)
    else:
      return FieldFurnaceRead(problem: "the field furnace contents changed; I preserved the pending batch")
  if live != batch.remaining:
    return FieldFurnaceRead(problem: "the field furnace quantity changed; I preserved the pending batch")

proc confirmFurnaceTransfer*(batch: FurnaceBatch, receipt: FurnaceTransfer, moved: int): FurnaceTransferPatch =
  ## Derive new quantities from the saved pre-action values so reconciliation is idempotent.
  if moved < 0:
    return FurnaceTransferPatch(problem: "the confirmed furnace quantity is invalid")
  case receipt.operation
  of "load":
    if receipt.item == batch.input and receipt.direction == "deposit" and moved <= receipt.inputRemaining:
      return FurnaceTransferPatch(remaining: some(receipt.remaining + moved),
        inputRemaining: some(receipt.inputRemaining - moved))
  of "fuel":
    if receipt.item == batch.fuel and receipt.direction == "deposit" and moved <= receipt.fuelRemaining:
      return FurnaceTransferPatch(fuelRemaining: some(receipt.fuelRemaining - moved))
  of "collect":
    if receipt.item == batch.output and receipt.direction == "withdraw" and moved <= receipt.remaining:
      return FurnaceTransferPatch(remaining: some(receipt.remaining - moved), collected: some(receipt.collected + moved))
  of "store":
    if not receipt.field and receipt.item == batch.output and receipt.direction == "deposit" and moved <= receipt.collected:
      return FurnaceTransferPatch(collected: some(receipt.collected - moved),
        requestDelivered: some(receipt.delivered + moved), recordDestination: moved > 0)
  else:
    return FurnaceTransferPatch(problem: "unknown furnace transfer operation")
  FurnaceTransferPatch(problem: &"the confirmed {receipt.operation} transfer does not match the retained furnace batch")
