## Bind the shared trunk base inspection to the existing block surveys.

import
  std/tables,
  ../[lua53, lua_fields],
  ../terrain_skills/lua_box,
  ./[ground, lua_crown]

proc luaTreeGroundBounds(L: PState): cint {.cdecl.} =
  let (low, high) = rootSurveyBounds(L.readCrown(1))
  for coordinate in [low.x, low.y, low.z, high.x, high.y, high.z]:
    L.pushinteger(coordinate)
  6

proc luaTreeGround(L: PState): cint {.cdecl.} =
  let tree = L.readCrown(1)
  var survey = L.readBounds(2)
  if tree.observesRootGround(survey):
    let (low, high) = tree.rootSurveyBounds()
    for x in low.x..high.x:
      for y in low.y..high.y:
        for z in low.z..high.z:
          let key = $x & "," & $y & "," & $z
          if L.getfield(3, key.cstring) == TSTRING: survey.blocks[(x, y, z)] = L.toString(-1)
          L.pop()
  L.pushRecord(tree.rootedGround(survey))
  1

proc luaInspectRootedTree(L: PState): cint {.cdecl.} =
  L.pushRecord(inspectRootedTree(L.cellAt(1), L.readBox(2, 3), L.toBool(4)))
  1

proc registerTreeGround*(L: PState) =
  L.register("nativeTreeGroundBounds", luaTreeGroundBounds)
  L.register("nativeTreeGround", luaTreeGround)
  L.register("nativeInspectRootedTree", luaInspectRootedTree)
