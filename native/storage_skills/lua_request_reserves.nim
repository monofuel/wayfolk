## Bind the current request receipts to shared stock accounting.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
  ./request_reservations

proc stockInMap(L: PState; index: cint; key, item: cstring): Option[int] =
  ## Keep absent quantities distinct from observed zero pickup baselines.
  if L.getfield(index, key) == TTABLE: result = L.intField(L.absIndex(-1), item)
  L.pop()

proc ingredientReserve(L: PState; index: cint; key, item: cstring): int =
  ## Read one ingredient held by a material or tool recipe.
  if L.getfield(index, key) == TTABLE:
    let map: cstring = if key == "toolPreparation": "reserve" else: "ingredientReserve"
    result = L.stockInMap(L.absIndex(-1), map, item).get(0)
  L.pop()

proc readPlacement(L: PState; request: cint; item: cstring): Option[StockPlacement] =
  ## Read only this material's baseline and actual placement debits.
  if L.getfield(request, "materials") == TTABLE:
    if L.getfield(-1, item) == TTABLE:
      let slot = L.absIndex(-1)
      result = some(StockPlacement(baseline: L.intField(slot, "baseline").get(0),
        needed: L.intField(slot, "needed").get(0), used: L.intField(slot, "used").get(0)))
    L.pop()
  L.pop()

proc readOutputs(L: PState; request: cint; item: cstring): seq[StockCraftOutput] =
  ## Read each original output slot without treating an unsupported output as work.
  if L.getfield(request, "outputs") == TTABLE:
    let outputs = L.absIndex(-1)
    var i = 1
    while L.geti(outputs, i) == TTABLE:
      let row = L.absIndex(-1)
      var output = StockCraftOutput(item: L.textField(row, "item"), count: L.intField(row, "count").get(0),
        delivered: L.intField(row, "delivered").get(0), ingredient: L.stockInMap(row, "ingredientReserve", item).get(0))
      discard L.getfield(row, "unsupported")
      output.unsupported = L.toBool(-1)
      L.pop()
      result.add output
      L.pop()
      inc i
    L.pop()
  L.pop()

proc foodLoanCount(L: PState; request: cint; item: cstring): int =
  ## Read the exact held stack even when the accepted request is no longer active.
  if L.getfield(request, "consolidation") == TTABLE:
    if L.getfield(-1, "batch") == TTABLE:
      if L.textField(-1, "item") == $item:
        result = L.intField(-1, "count").get(0)
    L.pop()
  L.pop()

proc readStockReceipt(L: PState; request: cint; item: cstring; includeFood: bool): StockReceipt =
  ## Project the relevant item rather than copying unrelated request details.
  result.kind = requestStockKind(L.textField(request, "kind"))
  result.status = L.textField(request, "status")
  result.toolHeld = L.ingredientReserve(request, "toolPreparation", item)
  if includeFood: result.foodHeld = L.foodLoanCount(request, item)
  case result.kind
  of construction:
    result.material = L.readPlacement(request, item)
    result.materialIngredient = L.ingredientReserve(request, "materialCraft", item)
  of wood:
    if L.getfield(request, "wood") == TTABLE:
      let wood = L.absIndex(-1)
      result.original = L.stockInMap(wood, "original", item).get(0)
      result.collected = L.stockInMap(wood, "yield", item).get(0)
      result.delivered = L.stockInMap(wood, "stored", item).get(0)
    L.pop()
  of mineOre:
    result.original = L.stockInMap(request, "original", item).get(0)
    result.collected = L.stockInMap(request, "yield", item).get(0)
    result.delivered = L.stockInMap(request, "stored", item).get(0)
    result.preexisting = L.stockInMap(request, "preexisting", item).get(0)
    if L.getfield(request, "active") == TTABLE:
      result.pendingPickup = L.stockInMap(L.absIndex(-1), "baseline", item).isSome
    L.pop()
  of placeChests:
    result.count = L.intField(request, "count").get(0)
    result.consumed = L.intField(request, "chestConsumed").get(0)
  of craft:
    result.outputs = L.readOutputs(request, item)
  of other: discard

type StockRead = enum requestStock, loanOnly

proc stockOutstanding(L: PState; mode: StockRead): int =
  let
    item = L.toString(2)
    carried = L.toInt(3).int
    ingredients = L.toBool(4)
    hasExceptRequest = L.gettop() >= 5 and L.kind(5) != TNIL
    exceptTool = L.toString(6)
    # The previous Lua bundle reads these loans separately during a paired hot reload.
    includeFood = L.toBool(7)
  var index = 1
  while L.geti(1, index) == TTABLE:
    let row = L.absIndex(-1)
    discard L.getfield(row, "id")
    let excluded = hasExceptRequest and L.rawEqual(-1, 5) != 0
    let ownerId = if L.kind(-1) == TNIL: "nil" else: L.toString(-1)
    let toolOwner = "request:" & ownerId
    L.pop()
    if not excluded:
      case mode
      of requestStock:
        let receipt = L.readStockReceipt(row, item.cstring, includeFood)
        result += outstandingStock(receipt, item, carried, ingredients, exceptTool == toolOwner)
      of loanOnly:
        result += L.foodLoanCount(row, item.cstring)
    L.pop()
    inc index
  L.pop()

proc luaRequestStockOutstanding(L: PState): cint {.cdecl.} =
  ## Keep both the enclosing request and the already-owned tool exception.
  L.pushinteger(L.stockOutstanding(requestStock))
  1

proc luaFoodLoanOutstanding(L: PState): cint {.cdecl.} =
  ## Support the previous Lua bundle's separate food read during hot reload.
  L.pushinteger(L.stockOutstanding(loanOnly))
  1

proc registerRequestReserves*(L: PState) =
  ## Supply the request-held quantity to every ordinary material caller.
  L.register("nativeRequestStockOutstanding", luaRequestStockOutstanding)
  L.register("nativeFoodLoanOutstanding", luaFoodLoanOutstanding)
