## Convert actor observations and durable pasture plans at the Lua boundary.

import
  std/[options, tables],
  ../[crafting_skills, lua53, lua_fields, lua_values, pasture_skills],
  ../observations/queries, ../terrain_skills/lua_box,
  ./[gates, lua_herd]

proc siteAt(L: PState, index: cint): BlockPosition =
  BlockPosition(x: L.intField(index, "x").get, y: L.intField(index, "y").get, z: L.intField(index, "z").get)

proc luaPastureGround(L: PState): cint {.cdecl.} =
  L.pushbool(pastureGround(L.toString(1)))
  1

proc luaPastureAir(L: PState): cint {.cdecl.} =
  L.pushbool(pastureAir(L.toString(1)))
  1

proc luaPastureFootprint(L: PState): cint {.cdecl.} =
  L.pushRecord(L.siteAt(1).pastureFootprint)
  1

proc luaPastureTerrain(L: PState): cint {.cdecl.} =
  L.pushbool(pastureTerrain(L.readSparseCells(1), L.siteAt(2)))
  1

proc luaPastureBlueprint(L: PState): cint {.cdecl.} =
  var stock: Table[string, int]
  L.pushnil()
  while L.next(2) != 0:
    if L.kind(-2) == TSTRING and L.kind(-1) == TNUMBER:
      stock[L.toString(-2)] = L.toInt(-1).int
    L.pop()
  L.pushRecord(pastureBlueprint(L.siteAt(1), stock))
  1

proc luaPastureMaterials(L: PState): cint {.cdecl.} =
  let wood = L.textField(1, "wood")
  var cells: seq[string]
  if L.getfield(1, "cells") == TTABLE:
    let rows = L.absIndex(-1)
    var index = 1
    while L.geti(rows, index) == TTABLE:
      cells.add L.textField(L.absIndex(-1), "item")
      inc index
      L.pop()
    L.pop()
  L.pop()
  L.pushRecord(pastureMaterials(wood, cells))
  1

proc luaPastureInside(L: PState): cint {.cdecl.} =
  L.pushbool(pastureInside(L.numberField(1, "x"), L.numberField(1, "y"), L.numberField(1, "z"),
    L.numberField(2, "x"), L.numberField(2, "y"), L.numberField(2, "z"), L.toBool(3)))
  1

proc luaPasturePlacement(L: PState): cint {.cdecl.} =
  ## Reuse confirmed placement debit with the pasture terrain's replaceable cover.
  let observed = L.toString(2)
  let blockName = if observed.len > 0 and observed.pastureAir: "air" else: observed
  case workstationPlacement(L.toString(1), blockName, L.toInt(3, -1), L.toInt(4, -1))
  of wpConfirmed: L.pushbool(true)
  of wpUnchanged: L.pushbool(false)
  of wpUnknown: L.pushnil()
  1

proc gateGroup(L: PState, key: cstring): seq[int] =
  ## Recover the complete saved barrier, with a legacy single-cell fallback.
  if L.getfield(1, key) == TTABLE:
    let row = L.absIndex(-1)
    var i = 1
    while L.geti(row, i) == TNUMBER:
      result.add L.toInt(-1).int
      L.pop()
      inc i
    L.pop()
  L.pop()

proc luaPastureGateSwitch(L: PState): cint {.cdecl.} =
  ## Read the fitted gate groups from the original request, not nearby blocks.
  var plan = PasturePlan(inner: L.intField(1, "inner").get(0), outer: L.intField(1, "outer").get(0),
    innerGroup: L.gateGroup("innerGroup"), outerGroup: L.gateGroup("outerGroup"))
  if L.getfield(1, "cells") == TTABLE:
    let rows = L.absIndex(-1)
    var i = 1
    while L.geti(rows, i) == TTABLE:
      let row = L.absIndex(-1)
      let at = L.siteAt(row)
      plan.cells.add PastureCell(x: at.x, y: at.y, z: at.z, item: L.textField(row, "item"))
      L.pop()
      inc i
    L.pop()
  L.pop()
  L.pushRecord(gateSwitch(plan, L.toInt(2).int, L.toBool(3)))
  1

proc luaPastureGateObservation(L: PState): cint {.cdecl.} =
  ## Confirm the observed block and known boolean position.
  var opened: Option[bool]
  if L.getfield(2, "open") == TBOOLEAN: opened = some(L.toBool(-1))
  L.pop()
  L.pushstring($gateObservation(L.toString(1), L.textField(2, "block"), opened, L.toBool(3)))
  1

proc luaPastureGateAims(L: PState): cint {.cdecl.} =
  ## Prepare exact points on the observed gate for the actor to try in order.
  let at = L.siteAt(1)
  L.pushRecord(gateAims(PastureGate(x: at.x, y: at.y, z: at.z)))
  1

proc registerPasturePlan*(L: PState) =
  L.registerPastureHerd()
  L.register("nativePastureGround", luaPastureGround)
  L.register("nativePastureAir", luaPastureAir)
  L.register("nativePastureFootprint", luaPastureFootprint)
  L.register("nativePastureTerrain", luaPastureTerrain)
  L.register("nativePastureBlueprint", luaPastureBlueprint)
  L.register("nativePastureMaterials", luaPastureMaterials)
  L.register("nativePastureInside", luaPastureInside)
  L.register("nativePasturePlacement", luaPasturePlacement)
  L.register("nativePastureGateSwitch", luaPastureGateSwitch)
  L.register("nativePastureGateObservation", luaPastureGateObservation)
  L.register("nativePastureGateAims", luaPastureGateAims)
