## Count material still held by accepted work using its original receipts.

import
  std/options,
  ../request_schedule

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
