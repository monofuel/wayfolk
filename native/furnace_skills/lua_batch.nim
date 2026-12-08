## Read typed smelting state at the Lua boundary and apply verified deltas.

import
  std/[options, tables],
  ../[lua53, lua_fields],
  ../crafting_skills/lua_wire,
  ../observations/queries,
  ../storage_skills/physical_chests,
  ./[batch, heat, player_batch, supplies, workshop]

proc furnaceBatch(L: PState, index: cint): FurnaceBatch =
  FurnaceBatch(input: L.textField(index, "input"), output: L.textField(index, "output"),
    fuel: L.textField(index, "fuel"), inputRemaining: L.intField(index, "inputRemaining").get(0),
    remaining: L.intField(index, "remaining").get(0), fuelCount: L.intField(index, "fuelCount").get(0),
    fuelRemaining: L.intField(index, "fuelRemaining").get(0), collected: L.intField(index, "collected").get(0))

proc luaSmeltBatchLimit(L: PState): cint {.cdecl.} =
  var limit: Option[int]
  if L.gettop() > 0 and L.kind(1) != TNIL:
    if L.kind(1) != TNUMBER:
      L.pushnil()
      return 1
    try: limit = some(L.toInt(1).int)
    except LuaError:
      L.pushnil()
      return 1
  let count = smeltBatchLimit(limit)
  if count.isSome: L.pushinteger(count.get())
  else: L.pushnil()
  1

proc luaRequestedSmeltBatch(L: PState): cint {.cdecl.} =
  L.pushinteger(requestedSmeltBatch(L.intField(1, "requestedCount"),
    L.intField(1, "delivered").get(0), L.toBool(2)))
  1

proc luaRequestedSmeltStep(L: PState): cint {.cdecl.} =
  let
    counted = L.intField(1, "requestedCount").isSome
    batches = if L.kind(3) == TNUMBER: some(L.toInt(3).int) else: none(int)
    issue = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
  L.pushRecord(requestedSmeltStep(counted, L.toBool(2), batches, issue))
  1

proc smeltDestination(L: PState): Option[BlockPosition] =
  if L.getfield(1, "destination") == TTABLE:
    let (x, y, z) = (L.intField(-1, "x"), L.intField(-1, "y"), L.intField(-1, "z"))
    if x.isSome and y.isSome and z.isSome:
      result = some(BlockPosition(x: x.get(), y: y.get(), z: z.get()))
  L.pop()

proc luaRequestedSmeltReceipt(L: PState): cint {.cdecl.} =
  let issue = if L.kind(3) == TSTRING: some(L.toString(3)) else: none(string)
  L.pushRecord(requestedSmeltReceipt(L.toBool(2), L.intField(1, "delivered").get(0), L.smeltDestination(), issue))
  1

proc luaHeldSmeltingStock(L: PState): cint {.cdecl.} =
  let held = if L.kind(1) == TTABLE: heldSmeltingStock(L.furnaceBatch(1), L.toString(2)) else: 0
  L.pushinteger(held)
  1

proc luaWorkshopHeldStock(L: PState): cint {.cdecl.} =
  L.pushinteger(heldWorkshopStock(L.furnaceBatch(1), L.toString(2)))
  1

proc furnaceStack(L: PState, row: cint): FurnaceStack =
  FurnaceStack(item: L.textField(row, "item"), slot: L.intField(row, "slot").get(-1),
    count: L.intField(row, "count").get(0), ordinary: L.provenFalse(row, "custom"))

proc furnaceStacks(L: PState, tableIndex: cint): seq[FurnaceStack] =
  var index = 1
  while L.geti(tableIndex, index) == TTABLE:
    result.add L.furnaceStack(L.gettop())
    L.pop()
    inc index
  L.pop()

proc readFurnaceContents(L: PState, index: cint): FurnaceContents =
  if L.getfield(index, "items") == TTABLE:
    result = furnaceContents(L.furnaceStacks(L.gettop()))
  L.pop()

proc readFurnaceHeat(L: PState, index: cint): FurnaceHeat =
  let cook = L.intField(index, "cookTotalTicks").get(0)
  let contents = L.readFurnaceContents(index)
  result = FurnaceHeat(cookingTicks: (if cook > 0: cook else: 200),
    progress: L.intField(index, "cookTicks").get(0), activeTicks: L.intField(index, "burnTicks").get(0),
    storedTicks: L.intField(index, "storedFuelTicks").get(0),
    inputPresent: contents.input.isSome, fuel: contents.fuel, output: contents.output)

proc luaOrdinaryMetalOutput(L: PState): cint {.cdecl.} =
  L.pushbool(ordinaryMetalOutput(L.furnaceStack(1)))
  1

proc luaWorkshopStart(L: PState): cint {.cdecl.} =
  L.pushRecord(workshopStart(L.readFurnaceContents(1), L.toString(2), L.toBool(3)))
  1

proc luaWorkshopFuelRead(L: PState): cint {.cdecl.} =
  L.pushRecord(workshopFuelRead(L.readFurnaceContents(1)))
  1

proc luaWorkshopCollection(L: PState): cint {.cdecl.} =
  L.pushRecord(workshopCollection(L.readFurnaceContents(1), L.furnaceBatch(2), L.boolField(2, "startup")))
  1

proc luaWorkshopHeatSufficient(L: PState): cint {.cdecl.} =
  L.pushbool(workshopHeatSufficient(L.readFurnaceHeat(1), L.toInt(2).int))
  1

proc luaMetalFuelStep(L: PState): cint {.cdecl.} =
  L.pushRecord(metalFuelStep(L.readFurnaceHeat(1), L.intField(2, "remaining").get(0),
    L.textField(2, "fuel"), L.textField(2, "output")))
  1

proc luaMetalRecipeInputs(L: PState): cint {.cdecl.} =
  ## List ordered raw inputs for the requested metal, or for any workshop batch.
  L.pushRecord(metalRecipeInputs(L.toString(1)))
  1

proc luaSmeltSupplyNeed(L: PState): cint {.cdecl.} =
  ## Apply the observed carried count, stored stock, and reserve to the next fetch.
  L.pushinteger(smeltSupplyNeed(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int,
    L.toInt(4).int, L.toInt(5).int))
  1

proc furnaceNames(L: PState): seq[string] =
  ## Read the Lua adapter's ordered list of observed item identifiers.
  var index = 1
  while L.geti(1, index) == TSTRING:
    result.add L.toString(-1)
    L.pop()
    inc index
  L.pop()

proc optionalSmeltCount(L: PState, index: cint): Option[int] =
  ## Read an optional numeric quantity without interpreting an unavailable read as zero.
  if L.kind(index) == TNUMBER: some(L.toInt(index).int) else: none(int)

proc smeltProblem(L: PState, index: cint): Option[string] =
  ## Keep an absent diagnosis distinct from a reported problem.
  if L.kind(index) == TSTRING: some(L.toString(index)) else: none(string)

proc luaCarriedSmeltCandidates(L: PState): cint {.cdecl.} =
  ## Identify carried recipe items for a fresh ordinary-metadata read.
  var counts: Table[string, int]
  var slot = 1
  while L.geti(2, slot) == TTABLE:
    counts.mgetOrPut(L.textField(-1, "item"), 0) += L.intField(-1, "count").get(0)
    L.pop()
    inc slot
  L.pop()
  L.pushRecord(smeltSupplyCandidates(L.furnaceNames(), counts))
  1

proc luaNextLoadedSmeltCandidate(L: PState): cint {.cdecl.} =
  ## Read the current census after any earlier candidate removed inaccessible sources.
  proc count(name: string): int =
    ## Read only the item currently considered in the recipe's preference order.
    if L.getfield(2, name.cstring) == TTABLE:
      result = L.intField(-1, "count").get(0)
    L.pop()

  L.pushRecord(nextLoadedSmeltCandidate(L.furnaceNames(), L.toInt(3).int, count))
  1

proc luaSmeltWithdrawalLimit(L: PState): cint {.cdecl.} =
  ## Cap a single ordinary stock withdrawal at the normal smelting batch size.
  L.pushinteger(smeltWithdrawalLimit(L.optionalSmeltCount(1)))
  1

proc luaSmeltWithdrawalReceipt(L: PState): cint {.cdecl.} =
  ## Classify the exact remainder reported by the existing physical transfer.
  L.pushRecord(smeltWithdrawalReceipt(L.toInt(1).int, L.optionalSmeltCount(2), L.smeltProblem(3)))
  1

proc luaSmeltInputReceipt(L: PState): cint {.cdecl.} =
  ## Classify a carried or fetched candidate using its observed current count.
  L.pushRecord(smeltInputReceipt(L.optionalSmeltCount(1), L.smeltProblem(2),
    L.optionalSmeltCount(3).get(SmeltBatchCapacity)))
  1

proc luaFieldSmeltStockAfterFetch(L: PState): cint {.cdecl.} =
  ## Reconcile a supply withdrawal with the fresh ordinary carried-stock observation.
  L.pushRecord(fieldSmeltStockAfterFetch(L.optionalSmeltCount(1), L.smeltProblem(2), L.smeltProblem(3)))
  1

proc luaFieldWoodFuelNames(L: PState): cint {.cdecl.} =
  ## Present field fuel candidates derived from observed ordinary materials.
  L.pushRecord(fieldWoodFuelNames(L.furnaceNames()))
  1

proc luaObservedFuelNeeds(L: PState): cint {.cdecl.} =
  ## Convert the recipe adapter's reported burn times into whole-item requirements.
  let names = L.furnaceNames()
  var burnTicks: Table[string, int]
  if L.kind(2) == TTABLE:
    for name in names:
      let ticks = L.intField(2, name.cstring)
      if ticks.isSome: burnTicks[name] = ticks.get()
  L.pushRecord(observedFuelNeeds(names, burnTicks, L.toInt(3).int, L.toInt(4).int))
  1

proc luaPrepareMetalBatch(L: PState): cint {.cdecl.} =
  ## Return the input and fuel receipt before the first owned deposit.
  L.pushRecord(prepareMetalBatch(L.toString(1), L.toString(2), L.toString(3),
    L.toInt(4).int, L.toInt(5).int, L.toBool(6)))
  1

proc luaCharcoalFuel(L: PState): cint {.cdecl.} =
  L.pushRecord(charcoalFuel(L.readFurnaceHeat(1), L.toInt(2).int, L.toBool(3)))
  1

proc luaCharcoalRead(L: PState): cint {.cdecl.} =
  let hasItems = L.getfield(1, "items") == TTABLE
  L.pop()
  let read = if hasItems: charcoalRead(L.readFurnaceContents(1), L.toString(2), L.toInt(3).int)
    else: CharcoalRead(problem: "cannot verify the charcoal furnace")
  L.pushRecord(read)
  1

proc luaWorkshopFurnaceDeadline(L: PState): cint {.cdecl.} =
  L.pushinteger(workshopFurnaceDeadline(L.toNumber(1).int64, L.toInt(2).int))
  1

proc luaReadFieldFurnace(L: PState): cint {.cdecl.} =
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE:
    L.pushRecord(FieldFurnaceRead(problem: "the field furnace inventory is unavailable"))
    return 1
  L.pushRecord(readFieldFurnace(L.furnaceBatch(1), L.furnaceStacks(2)))
  1

proc furnacePosition(L: PState, index: cint, field: cstring): Option[BlockPosition] =
  ## Read a recorded physical furnace or the station's chosen cell.
  if L.kind(index) != TTABLE: return
  discard L.getfield(index, field)
  result = L.observedPosition(-1)
  L.pop()

proc luaFieldFurnaceReady(L: PState): cint {.cdecl.} =
  ## Match the recorded location and floor to this exact live furnace observation.
  var slots: Option[int]
  if L.kind(5) == TTABLE:
    if L.getfield(5, "items") == TTABLE: slots = some(L.rawLen(-1).int)
    L.pop()
  let
    floor = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
    blockName = if L.kind(5) == TTABLE: L.textField(5, "block") else: ""
    burn = if L.kind(5) == TTABLE: L.intField(5, "burnTicks").get(0) else: 0
  L.pushbool(fieldFurnaceReady(L.furnacePosition(1, "cell"), L.observedPosition(2),
    L.furnacePosition(3, "cell"), L.optionalTextField(1, "floor"), floor, blockName, slots, burn))
  1

proc luaCommitFieldFurnaceReceipt(L: PState): cint {.cdecl.} =
  ## Stage confirmed reserves in the original request before the caller clears the batch.
  if L.kind(3) != TTABLE:
    L.pushbool(false)
    return 1
  discard L.getfield(2, "prior")
  let prior = L.itemCounts(L.gettop())
  L.pop()
  let request = if L.kind(4) == TNUMBER: some(L.toInt(4).int) else: none(int)
  let release = fieldFurnaceReceipt(L.furnaceBatch(3), L.intField(3, "owner"), request,
    L.furnacePosition(3, "furnace"), L.furnacePosition(2, "furnace"), L.textField(2, "item"), prior)
  if release.isSome:
    let receipt = release.get()
    L.pushRecord(receipt.reserves)
    L.setfield(1, "ingredientReserve")
    discard L.getfield(2, "station")
    L.setfield(1, "fieldFurnace")
    L.pushnil()
    L.setfield(1, "preparationBlocker")
    L.pushinteger(receipt.finished)
    L.setfield(2, "finished")
  L.pushbool(release.isSome)
  1

proc epochField(L: PState, index: cint; key: cstring): Option[int64] =
  if L.getfield(index, key) == TNUMBER: result = some(L.toNumber(-1).int64)
  L.pop()

proc luaPlayerFurnaceStep(L: PState): cint {.cdecl.} =
  let state = PlayerFurnaceBatch(input: L.textField(1, "input"), fuel: L.textField(1, "fuel"), output: L.toString(2),
    amount: L.intField(1, "amount").get(0), fuelCount: L.intField(1, "fuelCount").get(0),
    inputDeposited: L.intField(1, "inputDeposited").get(0), fuelDeposited: L.intField(1, "fuelDeposited").get(0),
    collected: L.intField(1, "collected").get(0), cookingTicks: L.intField(1, "cookingTicks").get(200),
    deadline: L.epochField(1, "untilAt"), recoveryDeadline: L.epochField(1, "recoveryUntilAt"))
  let last = CookingObservation(progress: L.intField(5, "progress"), advancedAt: L.epochField(5, "advancedAt"))
  var cooking: Option[FurnaceProgress]
  if L.getfield(3, "cooking") == TTABLE:
    let row = L.gettop()
    let progress = L.intField(row, "progress")
    if L.getfield(row, "lit") == TBOOLEAN and progress.isSome:
      cooking = some(FurnaceProgress(lit: L.toBool(-1), value: progress.get()))
    L.pop()
  L.pop()
  if L.getfield(3, "items") != TTABLE:
    L.pop()
    L.pushRecord(PlayerFurnaceStep(problem: "the owned furnace inventory is unavailable"))
    return 1
  let stacks = L.furnaceStacks(L.gettop())
  L.pop()
  L.pushRecord(playerFurnaceStep(state, stacks, cooking, last, L.toNumber(4).int64, L.toBool(6)))
  1

proc luaFurnaceDeadline(L: PState): cint {.cdecl.} =
  L.pushinteger(cookingDeadline(L.toNumber(1).int64, L.toInt(2).int, L.toInt(3, 200).int))
  1

proc luaRecoverPlayerFurnace(L: PState): cint {.cdecl.} =
  L.pushRecord(recoverExactFurnaceTransfer(L.textField(1, "direction"), L.intField(1, "amount").get(0),
    L.intField(1, "before").get(0), L.toInt(2).int))
  1

proc pushFurnaceConfirmation(L: PState; batch: FurnaceBatch): cint =
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE:
    L.pushRecord(FurnaceTransferPatch(problem: "the retained furnace transfer is unavailable"))
    return 1
  if L.getfield(2, "payload") != TTABLE:
    L.pop()
    L.pushRecord(FurnaceTransferPatch(problem: "furnace transfer payload is unavailable"))
    return 1
  let payload = L.gettop()
  discard L.getfield(payload, "key")
  let field = L.toBool(-1)
  L.pop()
  let receipt = FurnaceTransfer(operation: L.textField(payload, "operation"), item: L.textField(2, "item"),
    direction: L.textField(2, "direction"), field: field, remaining: L.intField(payload, "remaining").get(0),
    inputRemaining: L.intField(payload, "inputRemaining").get(0), fuelRemaining: L.intField(payload, "fuelRemaining").get(0),
    collected: L.intField(payload, "collected").get(0), delivered: L.intField(payload, "delivered").get(0))
  L.pop()
  L.pushRecord(confirmFurnaceTransfer(batch, receipt, L.toInt(3).int))
  1

proc luaConfirmFurnaceTransfer(L: PState): cint {.cdecl.} =
  L.pushFurnaceConfirmation(if L.kind(1) == TTABLE: L.furnaceBatch(1) else: FurnaceBatch())

proc luaConfirmCharcoalTransfer(L: PState): cint {.cdecl.} =
  var batch: FurnaceBatch
  if L.kind(1) == TTABLE:
    batch = L.furnaceBatch(1)
    batch.output = "charcoal"
    if batch.fuel == "": batch.fuel = "stick"
  L.pushFurnaceConfirmation(batch)

proc registerFurnaceBatch*(L: PState) =
  L.pushRecord(MetalRecipes.toTable())
  L.setglobal("workshopMetalRecipes")
  L.register("nativeSmeltBatchLimit", luaSmeltBatchLimit)
  L.register("nativeRequestedSmeltBatch", luaRequestedSmeltBatch)
  L.register("nativeRequestedSmeltStep", luaRequestedSmeltStep)
  L.register("nativeRequestedSmeltReceipt", luaRequestedSmeltReceipt)
  L.register("nativeOrdinaryMetalOutput", luaOrdinaryMetalOutput)
  L.register("nativeWorkshopStart", luaWorkshopStart)
  L.register("nativeWorkshopFuelRead", luaWorkshopFuelRead)
  L.register("nativeWorkshopCollection", luaWorkshopCollection)
  L.register("nativeWorkshopHeatSufficient", luaWorkshopHeatSufficient)
  L.register("nativeMetalFuelStep", luaMetalFuelStep)
  L.register("nativeMetalRecipeInputs", luaMetalRecipeInputs)
  L.register("nativeSmeltSupplyNeed", luaSmeltSupplyNeed)
  L.register("nativeCarriedSmeltCandidates", luaCarriedSmeltCandidates)
  L.register("nativeNextLoadedSmeltCandidate", luaNextLoadedSmeltCandidate)
  L.register("nativeSmeltWithdrawalLimit", luaSmeltWithdrawalLimit)
  L.register("nativeSmeltWithdrawalReceipt", luaSmeltWithdrawalReceipt)
  L.register("nativeSmeltInputReceipt", luaSmeltInputReceipt)
  L.register("nativeFieldSmeltStockAfterFetch", luaFieldSmeltStockAfterFetch)
  L.register("nativeFieldWoodFuelNames", luaFieldWoodFuelNames)
  L.register("nativeObservedFuelNeeds", luaObservedFuelNeeds)
  L.register("nativePrepareMetalBatch", luaPrepareMetalBatch)
  L.register("nativeCharcoalFuel", luaCharcoalFuel)
  L.register("nativeCharcoalRead", luaCharcoalRead)
  L.register("nativeWorkshopFurnaceDeadline", luaWorkshopFurnaceDeadline)
  L.register("nativeHeldSmeltingStock", luaHeldSmeltingStock)
  L.register("nativeWorkshopHeldStock", luaWorkshopHeldStock)
  L.register("nativeReadFieldFurnace", luaReadFieldFurnace)
  L.register("nativeFieldFurnaceReady", luaFieldFurnaceReady)
  L.register("nativeCommitFieldFurnaceReceipt", luaCommitFieldFurnaceReceipt)
  L.register("nativeConfirmFurnaceTransfer", luaConfirmFurnaceTransfer)
  L.register("nativeConfirmCharcoalTransfer", luaConfirmCharcoalTransfer)
  L.register("nativePlayerFurnaceStep", luaPlayerFurnaceStep)
  L.register("nativeFurnaceDeadline", luaFurnaceDeadline)
  L.register("nativeRecoverPlayerFurnace", luaRecoverPlayerFurnace)
