## Bind the retained portal frame and its ordinary placement receipts.

import
  std/options,
  ../[lua53, lua_fields, lua_values, terrain_skills],
  ./[portal_supplies, portals]

type PortalFramePlacement = object
  cell: PortalPoint
  slot, held: int
  pending: PortalPendingPlacement

proc portalCell*(L: PState, index: cint): TerrainCell =
  ## Decode the three exact block coordinates.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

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
  if slot.isNone or held.isNone:
    L.pushnil()
    L.pushstring("need more ordinary unreserved obsidian")
    return 2
  if L.frameCell(index) == 0 or L.boolField(-1, "placed"):
    L.pushnil()
    L.pushstring("the portal placement has no matching unplaced frame cell")
    return 2
  let (x, y, z) = L.portalCell(-1)
  L.pushRecord(PortalFramePlacement(cell: PortalPoint(x: x, y: y, z: z),
    slot: slot.get(), held: held.get(), pending: portalPendingPlacement(L.intField(1, "id").get(), index, before.get())))
  1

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

proc registerPortalFrame*(L: PState) =
  L.register("nativeNextPortalFrameCell", luaNextPortalFrameCell)
  L.register("nativeAdmitPortalFrameCell", luaAdmitPortalFrameCell)
  L.register("nativePortalFrameHeld", luaPortalFrameHeld)
  L.register("nativeStagePortalFramePlacement", luaStagePortalFramePlacement)
  L.register("nativePortalFrameOutcome", luaPortalFrameOutcome)
