## Bind the current request receipts to shared stock accounting.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
  ./[lua_reservation_index, request_reservations]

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

proc readJobStockHold(L: PState, index: cint, item: cstring): Option[JobStockHold] =
  ## Read only the material held by one job. Accepted request ingredients are counted by their own rows.
  if L.kind(index) != TTABLE or L.textField(index, "kind") == "request": return
  let top = L.gettop()
  defer: L.settop(top)
  var hold = JobStockHold(id: L.textField(index, "id"))
  if L.getfield(index, "plan") == TTABLE:
    let plan = L.gettop()
    hold.ingredients = L.ingredientReserve(plan, "toolPreparation", item)
    if L.getfield(plan, "trade") == TTABLE:
      let trade = L.gettop()
      hold.tradeReserve = L.stockInMap(trade, "reserve", item).get(0)
      hold.tradeFunds = L.stockInMap(trade, "funds", item).get(0)
      if L.getfield(trade, "holding") == TTABLE and L.textField(-1, "item") == $item:
        hold.tradeOutput = L.intField(-1, "count").get(0)
  some(hold)

proc luaJobStockHeld(L: PState): cint {.cdecl.} =
  ## Project foreground, parked and transient stock into the shared custody calculation.
  let item = L.toString(1)
  let transient = if L.kind(5) == TTABLE: L.ingredientReserve(5, "toolPreparation", item.cstring) else: 0
  L.pushinteger(jobStockHeld(L.readJobStockHold(3, item.cstring), L.readJobStockHold(4, item.cstring),
    transient, L.toString(2)))
  1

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

proc lampRecovery(L: PState, holds: cint; item: string): int =
  if L.getfield(holds, "posts") == TTABLE:
    let posts = L.absIndex(-1)
    var index = 1
    while L.geti(posts, index) == TTABLE:
      let post = L.absIndex(-1)
      if L.getfield(post, "relocation") == TTABLE:
        if L.getfield(-1, "recovery") == TTABLE:
          if item == "torch": result = max(result, L.intField(-1, "torch").get(0))
          elif item == L.textField(post, "fence"): result = max(result, L.intField(-1, "fence").get(0))
        L.pop()
      L.pop(2)
      inc index
    L.pop()
  L.pop()

proc luaCarriedStockFloor(L: PState): cint {.cdecl.} =
  ## Read the action adapter's current holds and reconcile the carried reserve.
  let item = L.toString(1)
  var holds = CarriedStockHolds(outstanding: L.intField(2, "outstanding").get(0),
    workshop: L.intField(2, "workshop").get(0), carried: L.intField(2, "carried").get(0),
    spendWorking: L.boolField(2, "spendWorking"), bestTool: L.boolField(2, "bestTool"),
    weapon: L.textField(2, "weapon") == item, stoneBatch: item == "cobblestone" and L.boolField(2, "stone"),
    lampMaterials: L.lampRecovery(2, item))
  if L.getfield(2, "meals") == TTABLE:
    holds.meals = L.intField(-1, item.cstring).get(0)
  elif L.toString(-1) == item:
    holds.meals = 8  # A still-loaded survival hold can predate per-item counts.
  L.pop()
  if item == "sugar_cane":
    if L.getfield(2, "cane") == TTABLE:
      holds.cane = some(StockRecovery(baseline: L.intField(-1, "beforeHave").get(0),
        collected: L.intField(-1, "expected").get(0), stored: L.intField(-1, "stored").get(0)))
    L.pop()
  if L.getfield(2, "shifting") == TTABLE and L.textField(-1, "item") == item:
    holds.shifting = some(StockRecovery(baseline: L.intField(-1, "baseline").get(0),
      collected: L.intField(-1, "collected").get(0), stored: L.intField(-1, "stored").get(0)))
  L.pop()
  if item == "chest":
    holds.pendingChest = L.getfield(2, "expansion") == TTABLE and L.textField(-1, "phase") != "placed"
    L.pop()
  L.pushinteger(carriedStockFloor(item, holds))
  1

proc registerRequestReserves*(L: PState) =
  ## Supply the request-held quantity to every ordinary material caller.
  L.registerReservationIndex()
  L.register("nativeRequestStockOutstanding", luaRequestStockOutstanding)
  L.register("nativeJobStockHeld", luaJobStockHeld)
  L.register("nativeFoodLoanOutstanding", luaFoodLoanOutstanding)
  L.register("nativeCarriedStockFloor", luaCarriedStockFloor)
