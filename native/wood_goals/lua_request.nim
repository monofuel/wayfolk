## Adapt the actual carried stock and the retained wood order to typed decisions.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, wood_goals],
  ../crafting_skills/lua_wire,
  ../storage_skills/recipe_budget,
  harvest_work

proc readGoal(L: PState, index: cint): HarvestGoal =
  if L.kind(index) == TTABLE:
    result = HarvestGoal(item: L.textField(index, "item"), count: L.intField(index, "count").get(0))

proc mapField(L: PState, index: cint, name: cstring): Table[string, int] =
  if L.getfield(index, name) == TTABLE:
    result = L.itemCounts(L.absIndex(-1))
  L.pop()

proc luaBeginWoodOrder(L: PState): cint {.cdecl.} =
  if L.getfield(1, "wood") != TTABLE:
    L.pop()
    L.createtable(0, 4)
    L.pushstring("preparing")
    L.setfield(-2, "phase")
    for field in ["original".cstring, "yield", "stored"]:
      L.createtable(0, 0)
      L.setfield(-2, field)
    L.pushvalue(-1)
    L.setfield(1, "wood")
  let phase = L.textField(L.absIndex(-1), "phase")
  L.pop()
  var fallback: Option[string]
  var requested = L.toInt(2).int
  discard L.getfield(1, "exactWood")
  if L.kind(-1) == TTABLE:
    fallback = L.optionalTextField(L.absIndex(-1), "destination")
    requested = L.intField(L.absIndex(-1), "count").get(requested)
  let goal = L.readGoal(L.absIndex(-1))
  L.pop()
  L.pushRecord(woodOrder(L.optionalTextField(1, "requestedDestination"), fallback,
    L.optionalTextField(1, "destination"), goal, phase, requested))
  1

proc luaPrepareWoodHarvest(L: PState): cint {.cdecl.} =
  ## Preserve the same carried baseline, actual reached chest and forestry pass.
  var original = L.mapField(1, "original")
  for item, count in L.itemCounts(2):
    original[item] = count
  L.pushItemMap(original)
  L.setfield(1, "original")
  L.pushinteger(L.toInt(3) + L.toInt(4))
  L.setfield(1, "goal")
  L.pushvalue(5)
  L.setfield(1, "felledBefore")
  L.pushvalue(6)
  L.setfield(1, "anchor")
  L.pushvalue(7)
  L.setfield(1, "pass")
  L.pushstring("harvesting")
  L.setfield(1, "phase")
  0

proc luaRecordWoodHarvest(L: PState): cint {.cdecl.} =
  let harvested = harvestDelivery(L.mapField(1, "original"), L.itemCounts(2),
    L.mapField(1, "stored"), L.readGoal(3))
  let usable = harvested.len > 0 or L.toBool(4)
  if usable:
    L.pushItemMap(harvested)
    L.setfield(1, "yield")
    L.pushstring("delivering")
    L.setfield(1, "phase")
  L.pushbool(usable)
  1

proc luaPlanWoodDelivery(L: PState): cint {.cdecl.} =
  L.pushRecord(woodDeliveryPlan(L.mapField(1, "yield"), L.mapField(1, "stored")))
  1

proc luaHarvestDelivery(L: PState): cint {.cdecl.} =
  L.pushItemMap(harvestDelivery(L.itemCounts(1), L.itemCounts(2), L.itemCounts(3), L.readGoal(4)))
  1

proc luaObservedTimber(L: PState): cint {.cdecl.} =
  if L.kind(1) != TTABLE:
    L.pushnil()
    return 1
  var stock: CarriedStock
  discard L.getfield(1, "counts")
  stock.counts = L.itemCounts(L.absIndex(-1))
  L.pop()
  if L.getfield(1, "unverified") == TTABLE:
    let items = L.absIndex(-1)
    L.pushnil()
    while L.next(items) != 0:
      if L.kind(-2) == TSTRING: stock.unverified[L.toString(-2)] = L.toBool(-1)
      L.pop()
  L.pop()
  L.pushRecord(observedTimber(stock, L.toString(2)))
  1

proc luaFinishHarvest(L: PState): cint {.cdecl.} =
  let before = L.intField(3, "felledBefore")
  let now = L.intField(3, "felledNow").get(0)
  L.pushRecord(finishHarvest(L.itemCounts(1), L.readGoal(2), L.intField(3, "carried").get(0),
    L.intField(3, "replants").get(0), now, before, L.boolField(3, "pendingCut"),
    L.textField(3, "plantingIssue"), L.textField(3, "pickupIssue")))
  1

proc registerTimberRequest*(L: PState) =
  ## Share harvested stock and completion facts with the actor's request adapter.
  L.register("nativeHarvestDelivery", luaHarvestDelivery)
  L.register("nativeObservedTimber", luaObservedTimber)
  L.register("nativeFinishHarvest", luaFinishHarvest)
  L.register("nativeBeginWoodOrder", luaBeginWoodOrder)
  L.register("nativePrepareWoodHarvest", luaPrepareWoodHarvest)
  L.register("nativeRecordWoodHarvest", luaRecordWoodHarvest)
  L.register("nativePlanWoodDelivery", luaPlanWoodDelivery)
