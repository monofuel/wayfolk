## Read the exact observed chest and inventory fields for food custody.

import
  std/[options, sets, tables],
  ../[food_storage, lua53, lua_fields, lua_values],
  ./merge_plan

proc optionalFlag(L: PState, index: cint, name: cstring): Option[bool] =
  ## A missing metadata flag must remain distinct from an observed false value.
  if L.getfield(index, name) == TBOOLEAN: result = some(L.toBool(-1))
  L.pop()

proc exactInteger(L: PState, index: cint, name: cstring, allowText = false): Option[int] =
  ## A partial or unavailable numeric slot field is not proof of a quantity.
  let kind = L.getfield(index, name)
  try:
    if kind == TNUMBER or (allowText and kind == TSTRING):
      result = some(L.toInt(-1).int)
  except LuaError:
    discard
  L.pop()

proc observedChest(L: PState, index: cint): Option[FoodChest] =
  ## Read a recorded cell without inventing a position or chest identity.
  if L.kind(index) != TTABLE: return
  let (x, y, z) = (L.exactInteger(index, "x", true), L.exactInteger(index, "y", true),
    L.exactInteger(index, "z", true))
  if x.isSome and y.isSome and z.isSome:
    result = some(FoodChest(x: x.get(), y: y.get(), z: z.get(), storageId: L.optionalTextField(index, "storageId")))

proc integerField(L: PState, key: cstring, value: int) =
  ## Keep the original integral field representation at the Lua boundary.
  L.pushinteger(value)
  L.setfield(-2, key)

proc pushChest(L: PState, chest: FoodChest) =
  ## Return just the exact block coordinates and its confirmed identity.
  L.createtable(0, 4)
  L.integerField("x", chest.x)
  L.integerField("y", chest.y)
  L.integerField("z", chest.z)
  if chest.storageId.isSome:
    L.pushstring(chest.storageId.get())
    L.setfield(-2, "storageId")

proc luaFoodChests(L: PState): cint {.cdecl.} =
  ## Select actual retained locations, with one record per physical chest cell.
  var
    locations: seq[Option[FoodChest]]
    layout: FoodChestLayout
  if L.kind(1) != TTABLE:
    layout.failure = "the request has no recorded food chest locations"
  else:
    var index = 1
    while L.geti(1, index) > TNIL:
      locations.add L.observedChest(L.absIndex(-1))
      L.pop()
      inc index
    L.pop()
    layout = selectedFoodChests(locations)
  if layout.failure != "":
    L.pushnil()
    L.pushnil()
    L.pushstring(layout.failure)
    return 3
  L.createtable(layout.locations.len.cint, 0)
  for index, chest in layout.locations:
    L.pushChest(chest)
    L.seti(-2, index + 1)
  L.createtable(0, layout.identities.len.cint)
  for key, identity in layout.identities:
    L.pushstring(identity)
    L.setfield(-2, key.cstring)
  2

proc observedSlot(L: PState, index: cint): FoodSlotObservation =
  ## Read only the fields an exact stack transfer can verify.
  FoodSlotObservation(index: L.exactInteger(index, "slot"), count: L.exactInteger(index, "count"),
    maximum: L.exactInteger(index, "maxCount"), item: L.optionalTextField(index, "item"),
    custom: L.optionalFlag(index, "custom"), food: L.optionalFlag(index, "food"))

proc pushSlot(L: PState, slot: FoodSlotObservation) =
  ## Export the already verified stack fields in their previous Lua format.
  L.createtable(0, 6)
  L.integerField("slot", slot.index.get())
  L.integerField("count", slot.count.get())
  L.integerField("maxCount", slot.maximum.get())
  L.pushstring(slot.item.get())
  L.setfield(-2, "item")
  L.pushbool(slot.custom.get())
  L.setfield(-2, "custom")
  L.pushbool(slot.food.get())
  L.setfield(-2, "food")

proc luaFoodSlots(L: PState): cint {.cdecl.} =
  ## Verify the observed container and translate each exact slot once.
  let at = L.observedChest(1)
  if at.isNone or L.kind(2) != TTABLE:
    L.pushnil()
    L.pushstring("food chest location or contents are unavailable")
    return 2
  discard L.getfield(2, "chestPeer")
  let paired = L.toBool(-1)
  L.pop()
  var view = FoodContainer(blockName: L.textField(2, "block"), identity: L.textField(2, "storageId"),
    paired: paired, guarded: L.boolField(2, "exactStackTransfer"), locked: L.optionalFlag(2, "containerProtected"),
    slots: L.exactInteger(2, "containerSlots").get(0))
  if L.getfield(2, "items") == TTABLE:
    view.hasItems = true
    let items = L.absIndex(-1)
    var index = 1
    while L.geti(items, index) > TNIL:
      view.items.add(if L.kind(-1) == TTABLE: L.observedSlot(L.absIndex(-1)) else: FoodSlotObservation())
      L.pop()
      inc index
    L.pop()
  L.pop()
  let slots = exactFoodSlots(at.get(), view)
  if slots.failure != "":
    L.pushnil()
    L.pushstring(slots.failure)
    return 2
  L.createtable(0, 27)
  for index, slot in slots.items:
    if slot.isSome:
      L.pushSlot(slot.get())
      L.seti(-2, index)
  L.pushstring(view.blockName)
  2

proc luaFoodSlotMatches(L: PState): cint {.cdecl.} =
  ## Confirm the real matching slot just before a write or during recovery.
  let slot = if L.kind(1) == TTABLE: some(L.observedSlot(1)) else: none(FoodSlotObservation)
  L.pushbool(matchesFoodSlot(slot, L.toString(2), L.toInt(3).int, L.toInt(4).int))
  1

proc luaFoodCarry(L: PState): cint {.cdecl.} =
  ## Confirm a free slot or the exact carried stack before a guarded transfer.
  var items: seq[FoodSlotObservation]
  var index = 1
  while L.geti(1, index) == TTABLE:
    items.add L.observedSlot(L.absIndex(-1))
    L.pop()
    inc index
  L.pop()
  let carry = foodCarry(items, L.toString(2), L.toInt(3).int)
  if carry.room: L.pushbool(true)
  elif carry.slot.isSome: L.pushinteger(carry.slot.get())
  else:
    L.pushnil()
    L.pushstring(carry.failure)
    return 2
  1

proc requiredInteger(L: PState, index: cint, key: cstring): int =
  ## Refuse to credit a transfer when a required receipt field is unavailable.
  let number = L.exactInteger(index, key)
  if number.isNone: raise newException(ValueError, "the food transfer has no " & $key)
  number.get()

proc chestField(L: PState, index: cint, key: cstring): Option[FoodChest] =
  ## Preserve the physical block location carried by an exact loan.
  discard L.getfield(index, key)
  result = L.observedChest(L.absIndex(-1))
  L.pop()

proc readFoodSurvey(L: PState, index: cint): seq[FoodChestView] =
  ## Preserve the established one-based survey rows and zero-based inventory slots.
  var row = 1
  while L.geti(index, row) == TTABLE:
    let observed = L.absIndex(-1)
    var view = FoodChestView(location: L.chestField(observed, "point").get(FoodChest()),
      blockName: L.textField(observed, "block"))
    if L.getfield(observed, "slots") == TTABLE:
      let slots = L.absIndex(-1)
      for i in 0..26:
        if L.geti(slots, i) == TTABLE:
          view.slots.items[i] = some(L.observedSlot(L.absIndex(-1)))
        L.pop()
    L.pop(2)
    result.add view
    inc row
  L.pop()

proc luaFoodMergePlans(L: PState): cint {.cdecl.} =
  ## Return exact planned loans and the observed slot counts after each successful merge.
  let plans = foodMergePlans(L.readFoodSurvey(1), L.toInt(2).int)
  L.createtable(plans.len.cint, 0)
  for index, plan in plans:
    L.pushRecord(plan)
    L.seti(-2, index + 1)
  1

proc readReceipt(L: PState, index: cint): FoodReceipt =
  ## Read the settled movement and its original bound intent.
  result = FoodReceipt(direction: L.textField(index, "direction"), item: L.textField(index, "item"),
    count: L.requiredInteger(index, "count"), slot: L.requiredInteger(index, "slot"),
    target: L.chestField(index, "target"))
  if L.getfield(index, "payload") != TTABLE:
    raise newException(ValueError, "the food transfer has no retained intent")
  let payload = L.absIndex(-1)
  result.sequence = L.requiredInteger(payload, "sequence")
  result.leg = L.textField(payload, "leg")
  discard L.getfield(payload, "exactStack")
  result.exact = L.toBool(-1)
  L.pop(2)

proc readStackGuard(L: PState, receipt: cint): Option[FoodStackGuard] =
  ## Treat a missing or partial guard as unverified prior slot contents.
  if L.getfield(receipt, "payload") == TTABLE:
    let payload = L.absIndex(-1)
    if L.getfield(payload, "exactStack") == TTABLE:
      let
        guard = L.absIndex(-1)
        count = L.exactInteger(guard, "count")
        maximum = L.exactInteger(guard, "maxCount")
      if count.isSome and maximum.isSome:
        result = some(FoodStackGuard(blockName: L.textField(guard, "block"),
          storageId: L.textField(guard, "storageId"), count: count.get(), maxCount: maximum.get()))
    L.pop()
  L.pop()

proc luaFoodRecovery(L: PState): cint {.cdecl.} =
  ## Load the retained receipt and compare it to the currently observed exact slot.
  let
    receipt = L.readReceipt(1)
    guard = L.readStackGuard(1)
    recovery = foodRecovery(receipt, guard, L.toInt(2).int)
  if recovery.failure != "":
    L.pushstring(recovery.failure)
  elif L.kind(4) == TSTRING:
    let slot = if L.kind(3) == TTABLE: some(L.observedSlot(3)) else: none(FoodSlotObservation)
    if L.toString(4) != guard.get().blockName or not matchesFoodSlot(
        slot, receipt.item, recovery.expected, guard.get().maxCount):
      L.pushstring("the recorded food slot disagrees with the pending transfer")
    else:
      L.pushnil()
  else:
    L.pushnil()
  1

proc readProgress(L: PState, index: cint): FoodProgress =
  ## Bind counters and identity to the saved loan that actually owns the food.
  result = FoodProgress(moved: L.exactInteger(index, "moved"), freedSlots: L.exactInteger(index, "freedSlots"),
    transfers: L.exactInteger(index, "transfers"), returned: L.exactInteger(index, "returned"))
  if L.getfield(index, "batch") == TTABLE:
    let batch = L.absIndex(-1)
    let source = L.chestField(batch, "source")
    if source.isNone: raise newException(ValueError, "the food loan has no observed source")
    result.batch = some(FoodLoan(source: source.get(), item: L.textField(batch, "item"),
      stage: L.textField(batch, "stage"), count: L.requiredInteger(batch, "count"),
      sequence: L.requiredInteger(batch, "sequence"), sourceSlot: L.requiredInteger(batch, "sourceSlot"),
      sourceCount: L.requiredInteger(batch, "sourceCount")))
  L.pop()
  if L.getfield(index, "last") == TTABLE:
    let last = L.absIndex(-1)
    let sequence = L.exactInteger(last, "sequence")
    if sequence.isSome:
      result.last = some(FoodTransfer(sequence: sequence.get(), leg: L.textField(last, "leg")))
  L.pop()

proc luaFoodMove(L: PState): cint {.cdecl.} =
  ## Decode only the physical chest and slot needed for this transfer leg.
  let leg = L.toString(2)
  let side: cstring = if leg == "merge": "target" else: "source"
  let at = L.chestField(1, side)
  if at.isNone: raise newException(ValueError, "the food loan has no recorded chest")
  var loan = FoodLoan(count: L.requiredInteger(1, "count"))
  if leg == "merge":
    loan.target = at.get()
    loan.targetBlock = L.textField(1, "targetBlock")
    loan.targetSlot = L.requiredInteger(1, "targetSlot")
    loan.targetCount = L.requiredInteger(1, "targetCount")
  else:
    loan.source = at.get()
    loan.sourceBlock = L.textField(1, "sourceBlock")
    loan.sourceSlot = L.requiredInteger(1, "sourceSlot")
    loan.sourceCount = L.requiredInteger(1, "sourceCount")
  L.pushRecord(foodMove(loan, leg))
  1

proc foodIdentity(L: PState, index: cint, chest: FoodChest): Option[string] =
  if L.kind(index) == TTABLE:
    result = L.optionalTextField(index, chest.chestKey().cstring)

proc luaFoodChestMatches(L: PState): cint {.cdecl.} =
  let chest = L.observedChest(2)
  L.pushbool(chest.isSome and chest.get().matchesFoodChest(L.foodIdentity(1, chest.get())))
  1

proc luaGuardFoodMove(L: PState): cint {.cdecl.} =
  let chest = L.chestField(1, "chest")
  if chest.isNone:
    L.pushRecord(FoodTransferGuard(problem: "the food loan has no recorded chest"))
    return 1
  let move = FoodMove(chest: chest.get(), blockName: L.textField(1, "blockName"),
    expected: L.requiredInteger(1, "expected"), restore: L.boolField(1, "restore"))
  let loan = FoodLoan(item: L.textField(2, "item"), maxCount: L.requiredInteger(2, "maxCount"),
    source: L.chestField(2, "source").get(FoodChest()), target: L.chestField(2, "target").get(FoodChest()))
  let slot = if L.kind(5) == TTABLE: some(L.observedSlot(5)) else: none(FoodSlotObservation)
  let identities = FoodTransferIdentities(selected: L.foodIdentity(3, move.chest),
    source: L.foodIdentity(3, loan.source), target: L.foodIdentity(3, loan.target))
  L.pushRecord(guardFoodMove(move, loan, identities, L.toString(4), slot, L.toBool(6), L.toBool(7)))
  1

proc luaChooseFoodMerge(L: PState): cint {.cdecl.} =
  var
    offers: seq[string]
    available, carried: HashSet[string]
    index = 1
  while L.geti(1, index) == TTABLE:
    if L.getfield(-1, "loan") == TTABLE:
      let item = L.textField(-1, "item")
      offers.add item
      if L.boolField(3, item.cstring): available.incl item
    else: offers.add ""
    L.pop(2)
    inc index
  L.pop()
  index = 1
  while L.geti(2, index) == TTABLE:
    if L.intField(-1, "count").get(0) > 0: carried.incl L.textField(-1, "item")
    L.pop()
    inc index
  L.pop()
  L.pushRecord(chooseFoodMerge(offers, carried, available))
  1

proc foodIssue(L: PState, index: cint): Option[string] =
  if L.kind(index) == TSTRING: some(L.toString(index)) else: none(string)

proc luaFoodMergeEndpoints(L: PState): cint {.cdecl.} =
  let loan = FoodLoan(source: L.chestField(1, "source").get(FoodChest()),
    target: L.chestField(1, "target").get(FoodChest()))
  let identities = FoodTransferIdentities(source: L.foodIdentity(2, loan.source),
    target: L.foodIdentity(2, loan.target))
  L.pushRecord(foodMergeEndpoints(loan, identities, L.foodIssue(3)))
  1

proc plannedFoodSlots(L: PState, views: cint, row: int): cint =
  if L.geti(views, row) != TTABLE or L.getfield(-1, "slots") != TTABLE:
    raise newException(ValueError, "the confirmed food transfer has no planning view")
  L.absIndex(-1)

proc plannedFoodSlot(L: PState, slots: cint, index: int): Option[FoodSlotObservation] =
  if L.geti(slots, index) == TTABLE: result = some(L.observedSlot(L.absIndex(-1)))
  L.pop()

proc writeFoodSlot(L: PState, slots: cint, index: int, stack: Option[FoodSlotObservation]) =
  if stack.isSome: L.pushSlot(stack.get())
  else: L.pushnil()
  L.seti(slots, index)

proc luaConfirmFoodMergeView(L: PState): cint {.cdecl.} =
  ## Apply the exact confirmed transfer to the next planning pass, never to the live container.
  if L.getfield(2, "loan") != TTABLE:
    raise newException(ValueError, "the confirmed food transfer has no plan")
  let
    batch = L.absIndex(-1)
    loan = FoodLoan(item: L.textField(batch, "item"), count: L.requiredInteger(batch, "count"),
      maxCount: L.requiredInteger(batch, "maxCount"), sourceCount: L.requiredInteger(batch, "sourceCount"),
      targetCount: L.requiredInteger(batch, "targetCount"), sourceSlot: L.requiredInteger(batch, "sourceSlot"),
      targetSlot: L.requiredInteger(batch, "targetSlot"))
    source = L.plannedFoodSlots(1, L.requiredInteger(2, "sourceView"))
    target = L.plannedFoodSlots(1, L.requiredInteger(2, "targetView"))
    sourceAfter = foodSlotAfterMerge(L.plannedFoodSlot(source, loan.sourceSlot),
      loan, loan.sourceCount, loan.sourceCount - loan.count)
    targetAfter = foodSlotAfterMerge(L.plannedFoodSlot(target, loan.targetSlot),
      loan, loan.targetCount, loan.targetCount + loan.count)
  L.writeFoodSlot(source, loan.sourceSlot, sourceAfter)
  L.writeFoodSlot(target, loan.targetSlot, targetAfter)
  0

proc luaFoodMergeDelivery(L: PState): cint {.cdecl.} =
  let count = L.requiredInteger(1, "count")
  L.pushRecord(foodMergeDelivery(L.textField(1, "item"), count, L.toInt(2).int,
    L.toBool(3), L.toBool(4), L.foodIssue(5)))
  1

proc luaFoodMergeRestoreNotice(L: PState): cint {.cdecl.} =
  L.pushstring(foodMergeRestoreNotice(L.textField(1, "item"), L.requiredInteger(1, "count"),
    L.toInt(2).int, L.toString(3), L.foodIssue(4)))
  1

proc luaFoodCustodyNotice(L: PState): cint {.cdecl.} =
  L.pushstring(foodCustodyNotice(L.textField(1, "item"), L.requiredInteger(1, "count"),
    L.foodIssue(2).get("the original food slot refused the return")))
  1

proc luaFoodSurveyProblem(L: PState): cint {.cdecl.} =
  L.pushRecord(foodSurveyProblem(L.foodIssue(1), L.toBool(2)))
  1

proc pushTransfer(L: PState, last: FoodTransfer) =
  ## Record the exact source, destination and confirmed number of items.
  L.createtable(0, 8)
  L.integerField("sequence", last.sequence)
  L.integerField("count", last.count)
  L.integerField("sourceSlot", last.sourceSlot)
  L.integerField("targetSlot", last.targetSlot)
  L.pushstring(last.leg)
  L.setfield(-2, "leg")
  L.pushstring(last.item)
  L.setfield(-2, "item")
  L.pushChest(last.source)
  L.setfield(-2, "source")
  L.pushChest(last.target)
  L.setfield(-2, "target")

proc luaSettleFoodReceipt(L: PState): cint {.cdecl.} =
  ## Apply typed progress in the original Lua row without discarding its other keys.
  let moved = L.toInt(3).int
  if moved == 0:
    L.pushbool(false)
    return 1
  var progress = L.readProgress(1)
  let changed = settleFoodReceipt(progress, L.readReceipt(2), moved)
  if changed:
    if progress.batch.isSome:
      discard L.getfield(1, "batch")
      L.pushstring(progress.batch.get().stage)
      L.setfield(-2, "stage")
      L.pop()
    else:
      L.pushnil()
      L.setfield(1, "batch")
      L.pushTransfer(progress.last.get())
      L.setfield(1, "last")
      for (field, value) in [("moved", progress.moved), ("freedSlots", progress.freedSlots),
          ("transfers", progress.transfers), ("returned", progress.returned)]:
        if value.isSome:
          L.pushinteger(value.get())
          L.setfield(1, field.cstring)
  L.pushbool(changed)
  1

proc luaPendingFoodWork(L: PState): cint {.cdecl.} =
  ## Read only the retained loan stage; execution still uses observed receipts.
  let stage = case L.kind(1)
    of TNIL: none(string)
    of TTABLE: some(L.textField(1, "stage"))
    else: some("")
  L.pushstring($pendingFoodWork(stage, L.toBool(2)))
  1

proc registerFoodGuards*(L: PState) =
  ## Expose only pure observation checks to the existing transfer executor.
  L.register("nativeFoodChests", luaFoodChests)
  L.register("nativeFoodSlots", luaFoodSlots)
  L.register("nativeFoodSlotMatches", luaFoodSlotMatches)
  L.register("nativeFoodCarry", luaFoodCarry)
  L.register("nativeFoodMove", luaFoodMove)
  L.register("nativeFoodChestMatches", luaFoodChestMatches)
  L.register("nativeGuardFoodMove", luaGuardFoodMove)
  L.register("nativeChooseFoodMerge", luaChooseFoodMerge)
  L.register("nativeFoodMergeEndpoints", luaFoodMergeEndpoints)
  L.register("nativeConfirmFoodMergeView", luaConfirmFoodMergeView)
  L.register("nativeFoodMergeDelivery", luaFoodMergeDelivery)
  L.register("nativeFoodMergeRestoreNotice", luaFoodMergeRestoreNotice)
  L.register("nativeFoodCustodyNotice", luaFoodCustodyNotice)
  L.register("nativeFoodSurveyProblem", luaFoodSurveyProblem)
  L.register("nativeFoodMergePlans", luaFoodMergePlans)
  L.register("nativeFoodRecovery", luaFoodRecovery)
  L.register("nativeSettleFoodReceipt", luaSettleFoodReceipt)
  L.register("nativePendingFoodWork", luaPendingFoodWork)
