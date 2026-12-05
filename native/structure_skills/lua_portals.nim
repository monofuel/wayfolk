## Pass observed portal volumes and saved frame coordinates to the shared skill.

import
  std/options,
  ../[crafting_skills, lua53, lua_fields, lua_values, terrain_skills],
  ../terrain_skills/lua_box,
  ./portals

proc portalCell(L: PState, index: cint): TerrainCell =
  ## Decode the three exact block coordinates.
  (L.intField(index, "x").get(), L.intField(index, "y").get(), L.intField(index, "z").get())

proc readFrame(L: PState, index: cint): PortalFrame =
  ## Read the verified aperture position and its horizontal axis.
  let (x, y, z) = L.portalCell(index)
  PortalFrame(x: x, y: y, z: z, axis: L.textField(index, "axis"))

proc luaPortalAir(L: PState): cint {.cdecl.} =
  ## Check whether the observed opening cell is empty.
  L.pushbool(portalAir(L.toString(1)))
  1

proc luaPortalCover(L: PState): cint {.cdecl.} =
  ## Check whether observed cover can be cleared for a new frame.
  L.pushbool(portalCover(L.toString(1)))
  1

proc luaPortalGround(L: PState): cint {.cdecl.} =
  ## Check the actual ground when looking for a level site.
  L.pushbool(portalGround(L.toString(1)))
  1

proc luaPortalFootprint(L: PState): cint {.cdecl.} =
  ## Return the exact box for the host's physical survey.
  L.pushRecord(portalFootprint(L.portalCell(1)))
  1

proc luaPortalPlan(L: PState): cint {.cdecl.} =
  ## Approve a frame only from a successfully scanned site.
  L.pushRecord(portalPlan(L.portalCell(1), L.readSparseCells(2)))
  1

proc luaPortalPlacement(L: PState): cint {.cdecl.} =
  ## Reconcile a mutation using an observed block and ordinary carried quantity.
  case portalPlacement(L.toString(1), L.toInt(2, -1), L.toInt(3, -1))
  of wpConfirmed: L.pushbool(true)
  of wpUnchanged: L.pushbool(false)
  of wpUnknown: L.pushnil()
  1

proc ignitionTool(L: PState, index: cint): Option[PortalIgnition] =
  ## Bind an ordinary flint and steel to its actual current slot and wear.
  let
    damage = L.intField(index, "damage").get(-1)
    maximum = L.intField(index, "maxDamage").get(0)
    custom = if L.provenFalse(index, "custom"): some(false) else: none(bool)
  if portalIgnitionTool(L.textField(index, "item"), custom, damage, maximum):
    result = some(PortalIgnition(ignitionSlot: L.intField(index, "slot").get(-1),
      toolDamage: damage, toolMaxDamage: maximum))

proc luaPortalIgnitionTool(L: PState): cint {.cdecl.} =
  ## Use identical eligibility for acquisition and the final ignition receipt.
  L.pushbool(L.ignitionTool(1).isSome)
  1

proc luaPortalIgnitionSlot(L: PState): cint {.cdecl.} =
  ## Confirm the requested hotbar slot after any equip action has reached the game.
  let slot = L.toInt(2).int
  var
    index = 1
    tool = none(PortalIgnition)
  while L.geti(1, index) == TTABLE:
    let entry = L.absIndex(-1)
    let observed = L.intField(entry, "slot")
    if slot in 0..8 and observed == some(slot):
      tool = L.ignitionTool(entry)
      break
    L.pop()
    inc index
  L.pushRecord(tool)
  1

proc luaInsidePortal(L: PState): cint {.cdecl.} =
  ## Compare a known block coordinate with the current frame, including its axis.
  L.pushbool(insidePortal(L.readFrame(1), (L.toInt(2).int, L.toInt(3).int, L.toInt(4).int)))
  1

proc luaPortalFrameIssue(L: PState): cint {.cdecl.} =
  ## Explain which part of the observed lit frame changed.
  let issue = portalFrameIssue(L.readFrame(1), L.readSparseCells(2))
  if issue == "": L.pushnil()
  else: L.pushstring(issue)
  1

proc luaArrivalPortal(L: PState): cint {.cdecl.} =
  ## Recognize the observable arrival shape without choosing a hidden destination.
  var
    cells: seq[TerrainCell]
    index = 1
  while L.geti(1, index) == TTABLE:
    cells.add L.portalCell(L.absIndex(-1))
    L.pop()
    inc index
  L.pop()
  let arrival = arrivalPortal(cells)
  L.pushRecord(arrival.frame)
  if arrival.reason == "": L.pushnil()
  else: L.pushstring(arrival.reason)
  2

proc luaPortalExits(L: PState): cint {.cdecl.} =
  ## Return already observed standing positions; the host still tries normal walking.
  L.pushRecord(portalExits(L.readFrame(1), L.readBox(2, 3)))
  1

proc registerPortals*(L: PState) =
  ## Expose portal decisions without performing movement or world mutations.
  L.register("nativePortalAir", luaPortalAir)
  L.register("nativePortalCover", luaPortalCover)
  L.register("nativePortalGround", luaPortalGround)
  L.register("nativePortalFootprint", luaPortalFootprint)
  L.register("nativePortalPlan", luaPortalPlan)
  L.register("nativePortalPlacement", luaPortalPlacement)
  L.register("nativePortalIgnitionTool", luaPortalIgnitionTool)
  L.register("nativePortalIgnitionSlot", luaPortalIgnitionSlot)
  L.register("nativeInsidePortal", luaInsidePortal)
  L.register("nativePortalFrameIssue", luaPortalFrameIssue)
  L.register("nativeArrivalPortal", luaArrivalPortal)
  L.register("nativePortalExits", luaPortalExits)
