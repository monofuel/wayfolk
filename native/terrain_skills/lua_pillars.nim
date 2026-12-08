## Pass shared pillar motion to the server and client input adapters.

import
  std/[options, strutils],
  ../[lua53, lua_fields],
  ../terrain_skills,
  ./[lua_box, pillars, restoration]

proc readPose(L: PState, index: cint): PillarPose =
  ## Read the actual current feet and horizontal movement.
  PillarPose(x: L.numberField(index, "x"), y: L.numberField(index, "y"), z: L.numberField(index, "z"),
    vx: L.numberField(index, "vx"), vz: L.numberField(index, "vz"), grounded: L.boolField(index, "onGround"))

proc luaPillarCell(L: PState): cint {.cdecl.} =
  L.pushRecord(pillarCell(L.readPose(1), L.toInt(2).int))
  1

proc luaPillarTop(L: PState): cint {.cdecl.} =
  ## Use the keys because legacy owned-block sets can hold boolean entries.
  var owned: seq[PillarCell]
  L.pushnil()
  while L.next(1) != 0:
    if L.kind(-2) == TSTRING:
      let coordinates = L.toString(-2).split(',', maxsplit = 3)
      if coordinates.len == 3:
        try: owned.add pillarCell(coordinates[0].parseInt(), coordinates[1].parseInt(), coordinates[2].parseInt())
        except ValueError: discard
    L.pop()
  L.pushRecord(highestNearbyPillar(owned, L.readPose(2)))
  1

proc luaPillarCenter(L: PState): cint {.cdecl.} =
  let column = pillarCell(L.intField(1, "x").get(), L.intField(1, "y").get(), L.intField(1, "z").get())
  L.pushRecord(pillarCentering(column, L.readPose(2), L.toBool(3)))
  1

proc luaPillarHeight(L: PState): cint {.cdecl.} =
  L.pushRecord(pillarHeight(L.toInt(1).int, L.readPose(2)))
  1

proc luaPillarPlacementCover(L: PState): cint {.cdecl.} =
  ## Keep the nearby observed thin cover in the real placement request.
  L.pushRecord(pillarPlacementCover(L.toString(1)))
  1

proc luaTemporarySoilCells(L: PState): cint {.cdecl.} =
  ## Expose the cells where the actor can look for temporary soil.
  L.pushRecord(temporarySoilCells(L.readPose(1)))
  1

proc excavationCell(L: PState, index: cint): Option[PillarCell] =
  if L.kind(index) != TTABLE: return
  let (x, y, z) = (L.intField(index, "x"), L.intField(index, "y"), L.intField(index, "z"))
  if x.isSome and y.isSome and z.isSome: result = some(pillarCell(x.get(), y.get(), z.get()))

proc luaPendingExcavation(L: PState): cint {.cdecl.} =
  ## Keep recovery bound to the job's original owned cell even if other openings exist.
  let pending = L.excavationCell(2)
  if pending.isNone or L.kind(1) != TTABLE:
    L.pushnil()
    return 1
  discard L.getfield(1, pending.get().key.cstring)
  if L.excavationCell(-1) != pending:
    L.pop()
    L.pushnil()
  1

proc clearPendingEdit(L: PState) =
  L.pushnil()
  L.setfield(1, "pending")

proc luaConfirmExcavation(L: PState): cint {.cdecl.} =
  ## Store the exact opened cell and its retained supply before clearing the cut intent.
  let cell = pillarCell(L.toInt(2).int, L.toInt(3).int, L.toInt(4).int)
  let replacement = if L.kind(5) == TSTRING: some(L.toString(5)) else: none(string)
  let reclaim = if L.kind(7) == TSTRING: some(L.toString(7)) else: none(string)
  discard L.getfield(1, "excavations")
  L.pushRecord(ExcavationReceipt(x: cell.x, y: cell.y, z: cell.z, replacement: replacement, reclaim: reclaim))
  L.pushvalue(6)
  L.setfield(-2, "supply")
  L.setfield(-2, cell.key.cstring)
  L.clearPendingEdit()
  0

proc luaForgetExcavation(L: PState): cint {.cdecl.} =
  ## Settle the known cell without altering other openings or the job's progress.
  discard L.getfield(1, "excavations")
  L.pushnil()
  L.setfield(-2, L.toString(2).cstring)
  L.clearPendingEdit()
  0

proc observedExcavation(L: PState): ExcavationRestoration =
  ## Read the existing excavation and distinguish an absent block from a failed survey.
  let cell = pillarCell(L.intField(1, "x").get(), L.intField(1, "y").get(), L.intField(1, "z").get())
  var observed: Option[string]
  if L.kind(2) == TTABLE:
    if L.geti(2, 1) == TTABLE:
      let blockName = L.textField(-1, "block")
      if blockName.len > 0: observed = some(blockName)
    elif L.kind(-1) == TNIL:
      observed = some("air")
    L.pop()
  excavationRestoration(cell, L.textField(1, "replacement"), observed)

proc luaExcavationRestoration(L: PState): cint {.cdecl.} =
  L.pushRecord(L.observedExcavation())
  1

proc luaExcavationRefillRecovery(L: PState): cint {.cdecl.} =
  ## Use the confirmed cell's key for any deletion from the excavation journal.
  let work = L.observedExcavation()
  discard L.getfield(1, "reclaim")
  L.pushRecord(excavationRefillRecovery(work.disposition, L.toBool(-1)))
  L.pushstring(work.cell.key)
  2

proc luaTemporaryBlockMatches(L: PState): cint {.cdecl.} =
  L.pushbool(temporaryBlockMatches(L.toString(1), L.toString(2), L.toBool(3)))
  1

proc luaTemporaryRecoveryStances(L: PState): cint {.cdecl.} =
  let target: TerrainCell = (L.intField(3, "x").get(), L.intField(3, "y").get(), L.intField(3, "z").get())
  let feet = Feet(x: L.numberField(4, "x"), y: L.numberField(4, "y"), z: L.numberField(4, "z"))
  L.pushRecord(temporaryRecoveryStances(L.readBox(1, 2), target, feet, L.toNumber(5), L.toNumber(6)))
  1

proc registerPillarMotion*(L: PState) =
  ## Expose geometry and input decisions alongside the existing settlement receipts.
  L.register("nativePillarCell", luaPillarCell)
  L.register("nativePillarTop", luaPillarTop)
  L.register("nativePillarCenter", luaPillarCenter)
  L.register("nativePillarHeight", luaPillarHeight)
  L.register("nativePillarPlacementCover", luaPillarPlacementCover)
  L.register("nativeTemporarySoilCells", luaTemporarySoilCells)
  L.register("nativePendingExcavation", luaPendingExcavation)
  L.register("nativeConfirmExcavation", luaConfirmExcavation)
  L.register("nativeForgetExcavation", luaForgetExcavation)
  L.register("nativeExcavationRestoration", luaExcavationRestoration)
  L.register("nativeExcavationRefillRecovery", luaExcavationRefillRecovery)
  L.register("nativeTemporaryBlockMatches", luaTemporaryBlockMatches)
  L.register("nativeTemporaryRecoveryStances", luaTemporaryRecoveryStances)
