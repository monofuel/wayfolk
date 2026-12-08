## Bind the retained portal frame and its ordinary placement receipts.

import
  std/options,
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ../terrain_skills/pillars,
  ./[portal_supplies, portals]

type PortalFramePlacement = object
  cell: PortalPoint
  slot, held: int
  pending: PortalPendingPlacement

proc portalCell*(L: PState, index: cint): TerrainCell =
  ## Decode the three exact block coordinates.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

proc readFrame*(L: PState, index: cint): PortalFrame =
  ## Read the verified aperture position and its horizontal axis.
  let (x, y, z) = L.portalCell(index)
  PortalFrame(x: x, y: y, z: z, axis: L.textField(index, "axis"))

proc observedFrame*(L: PState, index: cint): Option[PortalFrame] =
  ## Reject unusable observations without raising out of the actor's task.
  if L.kind(index) != TTABLE: return
  let table = L.absIndex(index)
  let top = L.gettop()
  defer: L.settop(top)
  for field in ["x".cstring, "y".cstring, "z".cstring]:
    discard L.getfield(table, field)
    if L.luaIsInteger(-1) == 0: return
    L.pop()
  try:
    result = some(L.readFrame(table))
  except LuaError:
    discard

proc frameCell(L: PState, index: int): cint =
  ## Leave the accepted portal and its indexed cell on the stack.
  if index <= 0 or L.getfield(1, "portal") != TTABLE: return 0
  let portal = L.gettop()
  if L.getfield(portal, "cells") == TTABLE and L.geti(-1, index) == TTABLE:
    result = portal

proc luaNextPortalFrameCell(L: PState): cint {.cdecl.} =
  let index = L.toInt(2).int + 1
  if L.frameCell(index) == 0: return 0
  let cell = L.absIndex(-1)
  L.pushinteger(index)
  L.pushvalue(cell)
  2

proc luaAdmitPortalFrameCell(L: PState): cint {.cdecl.} =
  let
    index = L.toInt(2).int
    observed = if L.kind(3) == TTABLE: some(L.textField(3, "block")) else: none(string)
    failure = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
    portal = L.frameCell(index)
  if portal == 0:
    L.pushnil()
    L.pushstring("the portal placement has no matching accepted request")
    return 2
  let (work, problem) = portalFrameAdmission(L.portalCell(portal), L.portalCell(-1), index,
    L.boolField(-1, "placed"), observed, failure)
  L.pushRecord(work)
  if work.isSome: return 1
  L.pushstring(problem)
  2

proc observedCount(L: PState, index: cint): Option[int] =
  if L.kind(index) == TNUMBER: result = some(L.toInt(index).int)

proc heldFrameStock(L: PState, observed: Option[int]): Option[int] =
  let top = L.gettop()
  defer: L.settop(top)
  if L.getfield(1, "materials") == TTABLE and L.getfield(-1, "obsidian") == TTABLE:
    result = portalFrameHeld(L.intField(-1, "baseline"), observed)

proc luaPortalFrameHeld(L: PState): cint {.cdecl.} =
  L.pushRecord(L.heldFrameStock(L.observedCount(2)))
  1

proc luaStagePortalFramePlacement(L: PState): cint {.cdecl.} =
  ## Bind the ordinary slot and count to the exact admitted frame cell and saved receipt.
  let
    index = L.toInt(2).int
    slot = L.observedCount(3)
    before = L.observedCount(4)
    held = L.heldFrameStock(before)
  if slot.isNone or slot.get() notin 0..8 or held.isNone:
    L.pushnil()
    L.pushstring("need more ordinary unreserved obsidian")
    return 2
  if L.frameCell(index) == 0 or L.boolField(-1, "placed"):
    L.pushnil()
    L.pushstring("the portal placement has no matching unplaced frame cell")
    return 2
  let (x, y, z) = L.portalCell(-1)
  let cell = PortalPoint(x: x, y: y, z: z)
  L.pushRecord(PortalFramePlacement(cell: cell, slot: slot.get(), held: held.get(),
    pending: portalPendingPlacement(L.intField(1, "id").get(), index, before.get(), cell)))
  1

proc observedPoint(L: PState, index: cint): Option[PortalPoint] =
  ## Read complete block coordinates from a retained cell or the issued observation plan.
  if L.kind(index) != TTABLE: return
  let (x, y, z) = (L.intField(index, "x"), L.intField(index, "y"), L.intField(index, "z"))
  if x.isSome and y.isSome and z.isSome: result = some(PortalPoint(x: x.get(), y: y.get(), z: z.get()))

proc readPendingPlacement(L: PState, index: cint): PortalPendingPlacement =
  ## Accept the older request-and-index wire and validate coordinates when retained.
  if L.kind(index) != TTABLE: return
  result = PortalPendingPlacement(kind: L.textField(index, "kind"), id: L.intField(index, "id").get(0),
    index: L.intField(index, "index").get(0), before: L.intField(index, "before").get(-1))
  if L.getfield(index, "cell") != TNIL:
    result.cell = L.observedPoint(-1)
    if result.cell.isNone: result.kind = ""
  L.pop()

proc placementRead(L: PState; pending: PortalPendingPlacement; cell: var cint): PortalPlacementRead =
  ## Decode the matching accepted request and leave its indexed frame cell available for settlement.
  var requestId: Option[int]
  if L.kind(1) == TTABLE and L.textField(1, "kind") == "portal":
    requestId = L.intField(1, "id")
    if L.frameCell(pending.index) != 0: cell = L.gettop()
  let point = if cell > 0: L.observedPoint(cell) else: none(PortalPoint)
  portalPlacementRead(pending, requestId, L.observedCount(3), point, cell > 0 and L.boolField(cell, "placed"))

proc luaBeginPortalPlacementRead(L: PState): cint {.cdecl.} =
  ## Select the exact cell to inspect, or retire a receipt that has already been applied.
  var cell: cint
  L.pushRecord(L.placementRead(L.readPendingPlacement(2), cell))
  1

proc obsidianLedger(L: PState, materials: cint): cint =
  ## Leave the accepted obsidian ledger on the stack when it is available.
  if L.kind(materials) == TTABLE and L.getfield(materials, "obsidian") == TTABLE:
    result = L.gettop()

proc applyPortalPlacement(L: PState; cell, ledger: cint; receipt: PortalPlacementReceipt) =
  ## Commit only the confirmed frame flag and used count.
  if receipt.used.isSome:
    L.pushbool(true)
    L.setfield(cell, "placed")
    L.pushRecord(receipt.used.get())
    L.setfield(ledger, "used")

proc luaSettlePortalPlacement(L: PState): cint {.cdecl.} =
  ## Recheck the current accepted cell and apply the genuine block and inventory observations.
  let
    pending = L.readPendingPlacement(2)
    observedCell = L.observedPoint(4)
    observed = if L.kind(5) == TTABLE: L.optionalTextField(5, "block") else: none(string)
    carried = L.observedCount(6)
    failure = if L.kind(7) == TSTRING: some(L.toString(7)) else: none(string)
  var cell: cint
  let read = L.placementRead(pending, cell)
  var ledger: cint
  if L.kind(1) == TTABLE:
    discard L.getfield(1, "materials")
    ledger = L.obsidianLedger(L.gettop())
  let used = if ledger > 0: L.intField(ledger, "used") else: none(int)
  let receipt = settlePortalPlacement(read, observedCell, used, observed, pending.before, carried, failure)
  L.applyPortalPlacement(cell, ledger, receipt)
  L.pushbool(receipt.settled)
  L.pushbool(receipt.used.isSome)
  L.pushRecord(receipt.problem)
  3

proc luaPortalPlacement(L: PState): cint {.cdecl.} =
  ## Keep the earlier placement binding available during a paired native and Lua reload.
  let ledger = L.obsidianLedger(1)
  let used = if ledger > 0: L.intField(ledger, "used") else: none(int)
  let receipt = portalPlacementReceipt(L.boolField(2, "placed"), used, L.toString(3),
    L.toInt(4, -1).int, L.toInt(5, -1).int)
  L.applyPortalPlacement(2, ledger, receipt)
  L.pushbool(receipt.settled)
  L.pushbool(receipt.used.isSome)
  2

proc luaPortalFrameOutcome(L: PState): cint {.cdecl.} =
  let
    attempt = L.toInt(3).int
    reason = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
    portal = L.frameCell(L.toInt(2).int)
  if portal == 0:
    L.pushRecord(PortalFrameOutcome(problem: some("the portal placement has no matching accepted request")))
  else:
    L.pushRecord(portalFrameOutcome(L.boolField(-1, "placed"), attempt, reason))
  1

proc luaNextPortalScaffoldRead(L: PState): cint {.cdecl.} =
  let
    feet = PortalPose(x: L.numberField(2, "x"), z: L.numberField(2, "z"))
    previous = if L.kind(3) == TTABLE:
      let (x, y, z) = L.portalCell(3)
      some(PortalPoint(x: x, y: y, z: z))
    else: none(PortalPoint)
    observed = if L.kind(4) == TTABLE: L.optionalTextField(4, "block") else: none(string)
    read = nextPortalScaffoldRead(L.intField(1, "baseY").get(), L.intField(1, "lift").get(),
      feet, previous, observed)
  L.pushRecord(read.cell)
  L.pushbool(read.clear)
  2

proc luaPortalScaffoldDirtReserve(L: PState): cint {.cdecl.} =
  let outstanding = portalSupplyReserve(L.toInt(2).int, L.toInt(3).int)
  discard L.getfield(1, "materials")
  discard L.getfield(-1, "dirt")
  L.pushinteger(portalSupplyReserve(L.intField(-1, "baseline").get(), outstanding))
  1

proc luaRememberPortalScaffoldBlock(L: PState): cint {.cdecl.} =
  ## Project the already confirmed temporary placement into the descent adapter's owned set.
  let cell = pillarCell(L.toInt(2).int, L.toInt(3).int, L.toInt(4).int)
  L.createtable(0, 1)
  L.pushvalue(5)
  L.setfield(-2, "block")
  L.setfield(1, cell.key.cstring)
  0

proc luaPortalScaffoldOutcome(L: PState): cint {.cdecl.} =
  let problem = if L.kind(4) == TSTRING: some(L.toString(4)) else: none(string)
  L.pushRecord(portalScaffoldOutcome(L.intField(1, "lift").get(), L.toBool(2), L.toBool(3), problem))
  1

proc registerPortalFrame*(L: PState) =
  L.register("nativeNextPortalFrameCell", luaNextPortalFrameCell)
  L.register("nativeAdmitPortalFrameCell", luaAdmitPortalFrameCell)
  L.register("nativePortalFrameHeld", luaPortalFrameHeld)
  L.register("nativeStagePortalFramePlacement", luaStagePortalFramePlacement)
  L.register("nativeBeginPortalPlacementRead", luaBeginPortalPlacementRead)
  L.register("nativeSettlePortalPlacement", luaSettlePortalPlacement)
  L.register("nativePortalPlacement", luaPortalPlacement)
  L.register("nativePortalFrameOutcome", luaPortalFrameOutcome)
  L.register("nativeNextPortalScaffoldRead", luaNextPortalScaffoldRead)
  L.register("nativePortalScaffoldDirtReserve", luaPortalScaffoldDirtReserve)
  L.register("nativeRememberPortalScaffoldBlock", luaRememberPortalScaffoldBlock)
  L.register("nativePortalScaffoldOutcome", luaPortalScaffoldOutcome)
