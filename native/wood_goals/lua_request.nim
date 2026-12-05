## Adapt the actual carried stock and the retained wood order to typed decisions.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, wood_goals],
  ../crafting_skills/lua_wire,
  ../storage_skills/recipe_budget

proc readGoal(L: PState, index: cint): HarvestGoal =
  if L.kind(index) == TTABLE:
    result = HarvestGoal(item: L.textField(index, "item"), count: L.intField(index, "count").get(0))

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
    L.intField(3, "replants").get(0), now, before, L.boolField(3, "pendingCut"), L.textField(3, "plantingIssue")))
  1

proc registerTimberRequest*(L: PState) =
  ## Share harvested stock and completion facts with the actor's request adapter.
  L.register("nativeHarvestDelivery", luaHarvestDelivery)
  L.register("nativeObservedTimber", luaObservedTimber)
  L.register("nativeFinishHarvest", luaFinishHarvest)
