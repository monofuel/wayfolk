## Convert actor observations and durable pasture plans at the Lua boundary.

import
  std/[options, tables],
  ../[lua53, lua_fields, lua_values, pasture_skills],
  ../observations/queries, ../terrain_skills/lua_box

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

proc registerPasturePlan*(L: PState) =
  L.register("nativePastureGround", luaPastureGround)
  L.register("nativePastureAir", luaPastureAir)
  L.register("nativePastureFootprint", luaPastureFootprint)
  L.register("nativePastureTerrain", luaPastureTerrain)
  L.register("nativePastureBlueprint", luaPastureBlueprint)
  L.register("nativePastureMaterials", luaPastureMaterials)
  L.register("nativePastureInside", luaPastureInside)
