## Count material still held by accepted work using its original receipts.

import
  std/options,
  ../request_schedule,
  ./recipe_budget

type
  StockRequestKind* = enum other, construction, wood, mineOre, placeChests, craft

  StockPlacement* = object
    baseline*, needed*, used*: int

  StockCraftOutput* = object
    item*: string
    count*, delivered*, ingredient*: int
    unsupported*: bool

  StockReceipt* = object
    kind*: StockRequestKind
    status*: string
    toolHeld*, materialIngredient*, foodHeld*: int
    material*: Option[StockPlacement]
    original*, collected*, delivered*, preexisting*: int
    pendingPickup*: bool
    count*, consumed*: int
    outputs*: seq[StockCraftOutput]

  StockRecovery* = object
    baseline*, collected*, stored*: int

  JobStockHold* = object
    id*: string
    ingredients*, tradeReserve*, tradeFunds*, tradeOutput*: int

  CarriedStockHolds* = object
    outstanding*, workshop*, meals*, lampMaterials*, carried*: int
    weapon*, bestTool*, stoneBatch*, pendingChest*, spendWorking*: bool
    cane*, shifting*: Option[StockRecovery]

proc jobStockHeld*(active, parked: Option[JobStockHold], transient: int, exceptOwner: string): int =
  ## Count a job once from its active receipt first, excluding only the specified owner's stock.
  if exceptOwner != "task": result = transient
  var previous = ""
  for job in [active, parked]:
    if job.isNone: continue
    let hold = job.get()
    if hold.id != "" and (hold.id == previous or exceptOwner == "job:" & hold.id): continue
    result += hold.ingredients + max(hold.tradeReserve, hold.tradeFunds) + hold.tradeOutput
    previous = hold.id

proc carriedStockFloor*(item: string, holds: CarriedStockHolds): int =
  ## Protect actual material obligations. Only routine stock can be waived.
  let
    working = workingStockFloor(item)
    spendWorking = holds.spendWorking and working > 0
  if not spendWorking and (working > 0 or holds.bestTool): result = 1
  if holds.weapon or holds.pendingChest: result = max(result, 1)
  result = max(result, max(holds.meals, holds.lampMaterials))
  for recovery in [holds.cane, holds.shifting]:
    if recovery.isSome:
      let stock = recovery.get()
      result = max(result, stock.baseline + stock.collected - stock.stored)
  # The active quarry owns the observed cobblestone load until it is stored.
  if holds.stoneBatch: result = holds.carried
  if not spendWorking: result = max(result, working)
  result = max(result, max(holds.outstanding, holds.workshop))

proc requestStockKind*(kind: string): StockRequestKind =
  ## Read the saved request kinds that retain working materials.
  case kind
  of "pasture", "portal", "structure": construction
  of "wood": wood
  of "mine_ore": mineOre
  of "place_chests": placeChests
  of "craft": craft
  else: other

proc outstandingStock*(receipt: StockReceipt; item: string; carried: int;
    includeIngredients, excludeTool: bool): int =
  ## Preserve exact outstanding stock and the original parked-work semantics.
  let
    active = requestActive(receipt.status)
    retainsMaterials = active or receipt.status == "parked"
  # A physical loan can still need to be returned after cancellation.
  result = receipt.foodHeld
  if retainsMaterials and not excludeTool: result += receipt.toolHeld
  if retainsMaterials and receipt.kind == construction:
    if receipt.material.isSome:
      let material = receipt.material.get()
      result += material.baseline + min(max(0, material.needed - material.used), max(0, carried - material.baseline))
    if includeIngredients: result += receipt.materialIngredient
  if not active: return
  case receipt.kind
  of wood:
    result += receipt.original + max(0, receipt.collected - receipt.delivered)
  of mineOre:
    var held = receipt.original + receipt.preexisting + max(0, receipt.collected - receipt.delivered)
    if receipt.pendingPickup: held = max(held, carried)
    result += held
  of placeChests:
    if item == "chest": result += max(0, receipt.count - receipt.consumed)
  of craft:
    for output in receipt.outputs:
      if output.unsupported: continue
      if output.item == item: result += output.count - output.delivered
      if includeIngredients and output.delivered < output.count: result += output.ingredient
  of other, construction: discard
