## Project planting decisions over the existing Lua memory and world observations.

import
  std/[options, sets, tables],
  ../[lua53, lua_fields, terrain_skills, tree_skills],
  ../crafting_skills/lua_wire,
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

proc readHistory(L: PState, passIndex: cint): seq[PlantingHistoryRow] =
  ## Decode both the original stump and each recorded relocation on the current pass.
  let passKind = L.kind(passIndex)
  let pass = L.toString(passIndex)
  var index = 1
  while L.geti(1, index) == TTABLE:
    let at = L.gettop()
    let stump = L.cellAt(at)
    let state = L.textField(at, "state")
    let samePass = L.getfield(at, "pass") == passKind and L.toString(-1) == pass
    L.pop()
    var replacement = none(TreeCell)
    if state == "replaced":
      if L.getfield(at, "to") == TTABLE:
        let dest = L.gettop()
        let (x, y, z) = (L.intField(dest, "x"), L.intField(dest, "y"), L.intField(dest, "z"))
        if x.isSome and y.isSome and z.isSome:
          replacement = some(TreeCell(x: x.get(), y: y.get(), z: z.get()))
      L.pop()
    let felled = if L.getfield(at, "felled") == TNUMBER: some(L.toNumber(-1)) else: none(float)
    result.add PlantingHistoryRow(stump: stump, replacement: replacement,
      state: state, currentPass: samePass, felled: felled)
    L.pop(2)
    inc index
  L.pop()

proc plantingRoots(L: PState, index: cint): seq[TreeCell] =
  ## Preserve the exact rooted footprint and recorded corner order.
  var row = 1
  while L.geti(index, row) == TTABLE:
    result.add L.cellAt(-1)
    L.pop()
    inc row
  L.pop()

proc luaPlantingHistoryRoom(L: PState): cint {.cdecl.} =
  L.pushbool(plantingHistoryRoom(L.readHistory(3), L.plantingRoots(2), L.toInt(4).int))
  1

proc luaSamePassGrowth(L: PState): cint {.cdecl.} =
  ## Match an observed root against its own current-pass planted location.
  let root = L.cellAt(2)
  let observed = TreeCell(x: root.x, y: L.toInt(3).int, z: root.z)
  L.pushbool(L.toBool(4) and samePassGrowth(L.readHistory(4), observed))
  1

proc luaReplantRoots(L: PState): cint {.cdecl.} =
  ## Return only the roots used by this species' real replanting skill.
  L.pushRecord(replantRoots(L.toString(1), L.plantingRoots(2)))
  1

proc luaUnsettledPlantingState(L: PState): cint {.cdecl.} =
  ## Select the durable state from an observed failed attempt.
  L.pushstring(unsettledPlantingState(L.toBool(1)))
  1

proc luaEditPlantingHistory(L: PState): cint {.cdecl.} =
  L.pushRecord(editPlantingHistory(L.readHistory(3), L.cellAt(2), L.toInt(4).int))
  1

proc luaPlantingAttempt(L: PState): cint {.cdecl.} =
  let available = if L.kind(1) == TNUMBER: some(L.toInt(1).int) else: none(int)
  L.pushRecord(plantingAttempt(available))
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

proc saplingSite(L: PState, index: cint): SaplingSite =
  SaplingSite(x: L.intField(index, "x").get(), z: L.intField(index, "z").get())

proc saplingFeet(L: PState, index: cint): Feet =
  Feet(x: L.numberField(index, "x"), z: L.numberField(index, "z"))

proc luaRecentSaplingSites(L: PState): cint {.cdecl.} =
  var
    stumps: seq[FelledStump]
    row = 1
  while L.geti(1, row) == TTABLE:
    let at = L.gettop()
    if L.getfield(at, "felled") == TNUMBER:
      stumps.add FelledStump(site: L.saplingSite(at), felled: L.toNumber(-1))
    L.pop(2)
    inc row
  L.pop()
  L.pushRecord(recentSaplingSites(stumps, L.saplingFeet(2), L.toNumber(3), L.toNumber(4)))
  1

proc luaSaplingDropNear(L: PState): cint {.cdecl.} =
  var
    drops: seq[SaplingDrop]
    row = 1
  while L.geti(2, row) == TTABLE:
    let at = L.gettop()
    drops.add SaplingDrop(item: L.textField(at, "item"), position: L.saplingFeet(at))
    L.pop()
    inc row
  L.pop()
  L.pushRecord(saplingDropNear(L.saplingSite(1), drops))
  1

proc luaApproachSaplingSite(L: PState): cint {.cdecl.} =
  L.pushbool(approachSaplingSite(L.saplingSite(1), L.saplingFeet(2), L.toBool(3), L.toBool(4)))
  1

proc carriedSaplings(L: PState, index: cint): Table[string, int] =
  var row = 1
  while L.geti(index, row) == TTABLE:
    let item = L.textField(-1, "item")
    if item.saplingItem: result.mgetOrPut(item, 0) += L.intField(-1, "count").get(0)
    L.pop()
    inc row
  L.pop()

proc luaCarriedSaplings(L: PState): cint {.cdecl.} =
  var count = 0
  for quantity in L.carriedSaplings(1).values: count += quantity
  L.pushinteger(count)
  1

proc luaSaplingsShort(L: PState): cint {.cdecl.} =
  L.pushbool(saplingsShort(L.itemCounts(1), L.itemCounts(2), L.carriedSaplings(3)))
  1

proc registerPlanting*(L: PState) =
  ## Expose planting operations to the existing actor policies.
  L.register("nativeSaplingItem", luaSaplingItem)
  L.register("nativeSaplingFor", luaSaplingFor)
  L.register("nativePlantingNeed", luaPlantingNeed)
  L.register("nativeTreeRootSoil", luaRootSoil)
  L.register("nativePlantingWork", luaPlantingWork)
  L.register("nativePlantingHistoryRoom", luaPlantingHistoryRoom)
  L.register("nativeSamePassGrowth", luaSamePassGrowth)
  L.register("nativeReplantRoots", luaReplantRoots)
  L.register("nativeUnsettledPlantingState", luaUnsettledPlantingState)
  L.register("nativeEditPlantingHistory", luaEditPlantingHistory)
  L.register("nativePlantingAttempt", luaPlantingAttempt)
  L.register("nativePlantingRetry", luaPlantingRetry)
  L.register("nativePlantingSupply", luaPlantingSupply)
  L.register("nativePlantingStock", luaPlantingStock)
  L.register("nativePlantingSites", luaPlantingSites)
  L.register("nativeRecentSaplingSites", luaRecentSaplingSites)
  L.register("nativeSaplingDropNear", luaSaplingDropNear)
  L.register("nativeApproachSaplingSite", luaApproachSaplingSite)
  L.register("nativeCarriedSaplings", luaCarriedSaplings)
  L.register("nativeSaplingsShort", luaSaplingsShort)
