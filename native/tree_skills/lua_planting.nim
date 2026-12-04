## Project planting decisions over the existing Lua memory and world observations.

import
  std/[options, sets, tables],
  ../[lua53, lua_fields],
  ../terrain_skills/lua_box,
  ./[lua_crown, planting]

proc luaSaplingItem(L: PState): cint {.cdecl.} =
  ## Identify planting supplies from the actual item ID.
  L.pushbool(L.toString(1).saplingItem)
  1

proc luaSaplingFor(L: PState): cint {.cdecl.} =
  ## Find the planting item for an already known species.
  L.pushstring(L.toString(1).saplingFor)
  1

proc luaPlantingNeed(L: PState): cint {.cdecl.} =
  ## Return the actual planting item and the chosen crown's required number.
  let species = L.textField(1, "species")
  let columns = L.readCrown(1).columns.len
  L.pushinteger(plantingNeed(species, columns))
  L.pushstring(species.saplingFor)
  2

proc luaRootSoil(L: PState): cint {.cdecl.} =
  ## Reuse the same ground check before planting and observing a rooted tree.
  L.pushbool(L.toString(1).rootSoil)
  1

proc luaPlantingWork(L: PState): cint {.cdecl.} =
  ## Read known scheduling fields while leaving original saved records in place.
  var records: seq[PlantingDebt]
  var index = 1
  while L.geti(1, index) == TTABLE:
    let retry = L.intField(-1, "retryAt")
    records.add PlantingDebt(state: L.textField(-1, "state"), species: L.textField(-1, "species"),
      reason: L.optionalTextField(-1, "reason"), retryAt: if retry.isSome: some(retry.get().int64) else: none(int64))
    L.pop()
    inc index
  L.pop()
  L.pushRecord(replantingWork(records, L.toInt(2)))
  1

proc luaPlantingRetry(L: PState): cint {.cdecl.} =
  ## Compute the next tick using the same retry rule that reads saved times.
  L.pushinteger(plantingRetry(L.toInt(1), L.toInt(2).int))
  1

proc luaPlantingSupply(L: PState): cint {.cdecl.} =
  ## Resolve the ordinary stock deficit without spending another job's reserve.
  L.pushRecord(plantingSupply(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int))
  1

proc luaPlantingStock(L: PState): cint {.cdecl.} =
  var
    stock, owed: Table[string, int]
    recent: HashSet[string]
  L.pushnil()
  while L.next(1) != 0:
    stock[L.toString(-2)] = L.intField(-1, "count").get(0)
    L.pop()
  L.pushnil()
  while L.next(2) != 0:
    owed[L.toString(-2)] = L.toInt(-1).int
    L.pop()
  L.pushnil()
  while L.next(4) != 0:
    recent.incl L.toString(-2)
    L.pop()
  L.pushRecord(plantingStock(stock, owed, L.toString(3), recent))
  1

proc luaPlantingSites(L: PState): cint {.cdecl.} =
  ## Use the surveyed box and retained coordinates; live players are checked by the caller.
  var occupied: HashSet[HorizontalCell]
  occupied.incl (L.toInt(6).int, L.toInt(7).int)
  var index = 1
  while L.geti(5, index) == TTABLE:
    let stump = L.cellAt(-1)
    occupied.incl (stump.x, stump.z)
    if L.getfield(-1, "to") == TTABLE:
      let replacement = L.cellAt(-1)
      occupied.incl (replacement.x, replacement.z)
    L.pop(2)
    inc index
  L.pop()
  L.pushRecord(replacementSites(L.readBox(1, 2), L.cellAt(3), L.toInt(4).int, occupied))
  1

proc registerPlanting*(L: PState) =
  ## Expose planting operations to the existing actor policies.
  L.register("nativeSaplingItem", luaSaplingItem)
  L.register("nativeSaplingFor", luaSaplingFor)
  L.register("nativePlantingNeed", luaPlantingNeed)
  L.register("nativeTreeRootSoil", luaRootSoil)
  L.register("nativePlantingWork", luaPlantingWork)
  L.register("nativePlantingRetry", luaPlantingRetry)
  L.register("nativePlantingSupply", luaPlantingSupply)
  L.register("nativePlantingStock", luaPlantingStock)
  L.register("nativePlantingSites", luaPlantingSites)
