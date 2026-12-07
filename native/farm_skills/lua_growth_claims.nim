## Read the settlement's actual saved footprints for the shared growth planner.

import
  std/[options, sets, tables],
  ../[lua53, lua_fields],
  ../structure_skills/[lua_plan, road_records],
  ./[growth_claims, wheat_growth]

proc claimCell(L: PState, index: cint, claims: var FarmGrowthClaims) =
  let
    x = L.intField(index, "x")
    z = L.intField(index, "z")
  if x.isSome and z.isSome: claims.occupied.incl (x.get(), z.get())

proc claimField(L: PState, index: cint, field: cstring, claims: var FarmGrowthClaims) =
  if L.getfield(index, field) == TTABLE: L.claimCell(L.gettop(), claims)
  L.pop()

proc savedClaims(L: PState, exceptPlot: Option[string]): FarmGrowthClaims =
  if L.getfield(1, "roads") == TTABLE:
    let roads = L.gettop()
    L.pushnil()
    while L.next(roads) != 0:
      let road = L.gettop()
      let tiles = readRoadTiles([L.textField(road, "route"), L.textField(road, "shoulder"),
        L.textField(road, "retained")], L.optionalTextField(road, "block"))
      let mayWiden = L.textField(road, "state") != "complete" or L.intField(road, "width").get(0) != 2
      result.claimRoad(tiles, mayWiden)
      L.claimField(road, "source", result)
      L.claimField(road, "target", result)
      L.pop()
  L.pop()
  L.pushnil()
  while L.next(2) != 0:
    L.claimCell(L.gettop(), result)
    L.pop()
  if L.getfield(1, "streetlights") == TTABLE:
    let lights = L.gettop()
    var row = 1
    while L.geti(lights, row) == TTABLE:
      let light = L.gettop()
      L.claimCell(light, result)
      L.claimField(light, "relocation", result)
      L.pop()
      inc row
    L.pop()
  L.pop()
  var row = 1
  while L.geti(3, row) == TTABLE:
    let plot = L.gettop()
    if L.optionalTextField(plot, "id") != exceptPlot: result.plots.add L.footprint(plot)
    L.pop()
    inc row
  L.pop()
  if L.kind(4) == TTABLE:
    L.claimField(4, "water", result)
    if L.getfield(4, "cells") == TTABLE:
      let cells = L.gettop()
      var row = 1
      while L.geti(cells, row) == TTABLE:
        L.claimCell(L.gettop(), result)
        L.pop()
        inc row
      L.pop()
    L.pop()
  if L.getfield(1, "buildings") == TTABLE:
    let buildings = L.gettop()
    L.pushnil()
    while L.next(buildings) != 0:
      if L.getfield(-1, "footprint") == TTABLE: result.buildings.add L.footprint(L.gettop())
      L.pop(2)
  L.pop()

proc luaFarmGrowthClaims(L: PState): cint {.cdecl.} =
  ## Return claimed rows for the planner and a lookup for the exact reserved cells.
  let exceptPlot = if L.kind(6) == TSTRING: some(L.toString(6)) else: none(string)
  let claims = L.savedClaims(exceptPlot)
  var rows: seq[WheatGrowthCell]
  if L.intField(5, "x0").isSome:
    let scope = L.footprint(5)
    for x in scope.x0..scope.x1:
      for z in scope.z0..scope.z1:
        claims.claimedCell(x, z, rows)
  else:
    var index = 1
    while L.geti(5, index) == TTABLE:
      let row = L.gettop()
      claims.claimedCell(L.intField(row, "x").get(), L.intField(row, "z").get(), rows)
      L.pop()
      inc index
    L.pop()
  var lookup: Table[string, bool]
  for row in rows: lookup[$row.x & "," & $row.z] = true
  L.pushRecord(rows)
  L.pushRecord(lookup)
  2

proc registerFarmGrowthClaims*(L: PState) =
  L.register("nativeFarmGrowthClaims", luaFarmGrowthClaims)
