## Present the observed room and its retained geometry to the chest planner.

import
  std/options,
  ../[crafting_skills, lua53, lua_fields, terrain_skills],
  ../terrain_skills/lua_box,
  chest_places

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
  L.pushinteger(capacityChestFloor(L.toInt(1).int, L.toInt(2).int, L.toInt(3).int))
  1

proc luaCapacityChestReceipt(L: PState): cint {.cdecl.} =
  let settled = capacityChestReceipt(L.textField(2, "block"), L.toBool(3),
    L.intField(2, "containerSlots").get(0), L.intField(1, "beforeChests").get().int64,
    L.toInt(4, -1), L.intField(1, "beforePlain"), L.toInt(5, -1).int)
  L.pushstring($settled)
  1

proc registerChestPlaces*(L: PState) =
  ## Share the same observed chest layout constraints across ordinary tasks.
  L.register("nativeChestSites", luaChestSites)
  L.register("nativeAvailableChestGroup", luaAvailableChestGroup)
  L.register("nativeRequestedChestDeficit", luaRequestedChestDeficit)
  L.register("nativeRequestedChestPlacement", luaRequestedChestPlacement)
  L.register("nativeCapacityChestFloor", luaCapacityChestFloor)
  L.register("nativeCapacityChestReceipt", luaCapacityChestReceipt)
