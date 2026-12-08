## Present the observed room and its retained geometry to the chest planner.

import
  std/options,
  ../[crafting_skills, lua53, lua_fields, terrain_skills],
  ../terrain_skills/lua_box,
  ./[chest_places, furnishing, lua_capacity_network]

proc cells(L: PState, list: cint): seq[TerrainCell] =
  ## Read positions of the recorded road and door cells at this level.
  var row = 1
  while L.geti(list, row) == TTABLE:
    result.add (L.intField(-1, "x").get(), L.intField(-1, "y").get(), L.intField(-1, "z").get())
    L.pop()
    inc row
  L.pop()

proc chestStand(L: PState, index: cint): Feet =
  Feet(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"))

proc luaAvailableChestGroup(L: PState): cint {.cdecl.} =
  ## Return only the cells of this group that preserve all previous approaches.
  var
    row = 1
    selected: seq[PlannedChestCell]
    candidate: ChestCandidate
  while L.geti(1, row) == TTABLE:
    var cell = PlannedChestCell(x: L.intField(-1, "x").get(), y: L.intField(-1, "y").get(),
      z: L.intField(-1, "z").get())
    if L.getfield(-1, "stand") == TTABLE: cell.stand = L.chestStand(-1)
    L.pop(2)
    selected.add cell
    inc row
  L.pop()
  if L.getfield(2, "cells") == TTABLE:
    for p in L.cells(-1): candidate.cells.add ChestCell(x: p.x, y: p.y, z: p.z)
  L.pop()
  if L.getfield(2, "stand") == TTABLE: candidate.stand = L.chestStand(-1)
  L.pop()
  L.pushRecord(availableChestGroup(selected, candidate, L.toInt(3).int))
  1

proc luaChestSites(L: PState): cint {.cdecl.} =
  ## Return eligible groups without walking or placing anything in the room.
  var farms: seq[FarmBed]
  var row = 1
  while L.geti(7, row) == TTABLE:
    farms.add FarmBed(x0: L.intField(-1, "x0").get(), z0: L.intField(-1, "z0").get(),
      x1: L.intField(-1, "x1").get(), z1: L.intField(-1, "z1").get(), floorY: L.intField(-1, "floorY").get())
    L.pop()
    inc row
  L.pop()
  let anchor = L.chestStand(2)
  let room = ChestRoom(blocks: L.readSparseCells(1), anchor: anchor, roads: L.cells(5), entrances: L.cells(6), farms: farms)
  let survey = chestSites(room, L.toInt(3).int, L.toBool(4), L.toNumber(8), L.toNumber(9))
  if survey.missingTable:
    L.pushnil()
    L.pushstring("cannot find the crafting table in the requested room")
    return 2
  L.pushRecord(survey.candidates)
  1

proc luaRequestedChestDeficit(L: PState): cint {.cdecl.} =
  ## Count only observed ordinary parts toward the remaining request.
  L.pushinteger(requestedChestDeficit(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int, L.toInt(4).int))
  1

proc luaRequestedChestPlacement(L: PState): cint {.cdecl.} =
  ## Reconcile the cell, observed container and exactly one consumed chest.
  case requestedChestPlacement(L.textField(1, "block"), L.toBool(2),
      L.intField(1, "containerSlots").get(0), L.toInt(3).int, L.toInt(4, -1), L.toInt(5, -1))
  of wpUnknown: L.pushnil()
  of wpConfirmed: L.pushbool(true)
  of wpUnchanged: L.pushbool(false)
  1

proc luaCapacityChestFloor(L: PState): cint {.cdecl.} =
  L.pushinteger(capacityChestFloor(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int,
    L.toInt(4).int, L.toInt(5).int))
  1

proc luaCapacityChestReceipt(L: PState): cint {.cdecl.} =
  let settled = capacityChestReceipt(L.textField(2, "block"), L.toBool(3),
    L.intField(2, "containerSlots").get(0), L.intField(1, "beforeChests").get().int64,
    L.toInt(4, -1), L.intField(1, "beforePlain"), L.toInt(5, -1).int)
  L.pushstring($settled)
  1

proc capacityStand(L: PState, row: cint): CapacityChestStand =
  if L.kind(row) == TTABLE:
    result = (L.intField(row, "x"), L.intField(row, "y"), L.intField(row, "z"))

proc capacityPlan(L: PState, row: cint): CapacityChestPlan =
  if L.kind(row) != TTABLE: return
  result = CapacityChestPlan(category: L.textField(row, "category"), building: L.textField(row, "building"),
    x: L.intField(row, "x"), y: L.intField(row, "y"), z: L.intField(row, "z"),
    floor: L.textField(row, "floor"), overflowFrom: L.textField(row, "overflowFrom"),
    raised: L.boolField(row, "raised"), labelsComplete: L.boolField(row, "labelsComplete"),
    phase: L.textField(row, "phase"), schema: L.intField(row, "schema"),
    target: L.intField(row, "chestTarget"), beforeTotal: L.intField(row, "beforeChests"),
    beforeOrdinary: L.intField(row, "beforePlain"), attempts: L.intField(row, "attempts"))
  discard L.getfield(row, "stand")
  result.stand = L.capacityStand(-1)
  L.pop()

proc luaCapacityChestKey(L: PState): cint {.cdecl.} =
  let key = capacityChestKey(L.capacityPlan(1))
  if key == "": L.pushnil()
  else: L.pushstring(key)
  1

proc luaSameCapacityChestPlan(L: PState): cint {.cdecl.} =
  L.pushbool(L.kind(1) == TTABLE and L.kind(2) == TTABLE and L.capacityPlan(1) == L.capacityPlan(2))
  1

proc luaCapacityChestReserve(L: PState): cint {.cdecl.} =
  L.pushinteger(capacityChestReserve(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int, L.toInt(4).int))
  1

proc writeCapacityReceipt(L: PState, plan: CapacityChestPlan) =
  L.pushstring(plan.phase)
  L.setfield(1, "phase")
  L.pushRecord(plan.beforeTotal)
  L.setfield(1, "beforeChests")
  L.pushRecord(plan.beforeOrdinary)
  L.setfield(1, "beforePlain")

proc luaStartCapacityChest(L: PState): cint {.cdecl.} =
  var plan = L.capacityPlan(1)
  let stock = FixtureStock(total: L.toInt(3).int, ordinary: L.toInt(4).int)
  let started = L.kind(1) == TTABLE and capacityChestStarted(plan, L.capacityStand(2), stock)
  if started:
    L.writeCapacityReceipt(plan)
    L.pushRecord(plan.schema)
    L.setfield(1, "schema")
    L.pushvalue(2)
    L.setfield(1, "stand")
  L.pushbool(started)
  1

proc luaVerifyCapacityChest(L: PState): cint {.cdecl.} =
  let stock = FixtureStock(total: L.toInt(2).int, ordinary: L.toInt(3).int)
  let problem = capacityChestCanPlace(L.capacityPlan(1), stock, L.toInt(4).int, L.toInt(5).int)
  L.pushbool(problem == "")
  L.pushstring(problem)
  2

proc luaSettleCapacityChest(L: PState): cint {.cdecl.} =
  var plan = L.capacityPlan(1)
  let outcome = case L.toString(2)
    of "wpConfirmed": wpConfirmed
    of "wpUnchanged": wpUnchanged
    else: wpUnknown
  let settled = plan.phase == "placing" and capacityChestSettled(plan, outcome)
  if settled:
    L.writeCapacityReceipt(plan)
    L.pushRecord(plan.attempts)
    L.setfield(1, "attempts")
  L.pushbool(settled)
  1

proc luaChangeCapacitySite(L: PState): cint {.cdecl.} =
  ## Commit only the accepted retry or the pressure from releasing an unplaced site.
  let current = L.capacityPlan(1)
  let (change, attempts) = changeCapacitySite(current, L.capacityPlan(2), L.toBool(7))
  case change
  of capacitySiteUnchanged: discard
  of capacitySiteRetry:
    L.pushinteger(attempts)
    L.setfield(1, "attempts")
  of capacitySiteRelease, capacitySiteCooldown:
    L.pushbool(true)
    L.setfield(3, current.category.cstring)
    if change == capacitySiteCooldown:
      L.writeCapacitySurveyBlock(4, current.category, L.toInt(5), some(L.toString(6)))
  L.pushstring($change)
  1

proc registerChestPlaces*(L: PState) =
  ## Share the same observed chest layout constraints across ordinary tasks.
  L.register("nativeChestSites", luaChestSites)
  L.register("nativeAvailableChestGroup", luaAvailableChestGroup)
  L.register("nativeRequestedChestDeficit", luaRequestedChestDeficit)
  L.register("nativeRequestedChestPlacement", luaRequestedChestPlacement)
  L.register("nativeCapacityChestFloor", luaCapacityChestFloor)
  L.register("nativeCapacityChestReceipt", luaCapacityChestReceipt)
  L.register("nativeCapacityChestKey", luaCapacityChestKey)
  L.register("nativeSameCapacityChestPlan", luaSameCapacityChestPlan)
  L.register("nativeCapacityChestReserve", luaCapacityChestReserve)
  L.register("nativeStartCapacityChest", luaStartCapacityChest)
  L.register("nativeVerifyCapacityChest", luaVerifyCapacityChest)
  L.register("nativeSettleCapacityChest", luaSettleCapacityChest)
  L.register("nativeChangeCapacitySite", luaChangeCapacitySite)
