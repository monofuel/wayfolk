## Supply observed blocks to the typed chest-label geometry.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ../terrain_skills/lua_box,
  labels

proc luaLabelStances(L: PState): cint {.cdecl.} =
  ## Return candidate faces and standing cells for the exact target.
  let chest = (L.intField(3, "x").get(), L.intField(3, "y").get(), L.intField(3, "z").get())
  let feet = Feet(x: L.numberField(4, "x"), y: L.numberField(4, "y"), z: L.numberField(4, "z"))
  let preferred = if L.kind(5) == TTABLE: L.intField(5, "face") else: none(int)
  L.pushRecord(L.readBox(1, 2).labelStances(chest, feet, preferred))
  1

proc luaLabelLines(L: PState): cint {.cdecl.} =
  let lines = labelLines(L.toString(1), L.toString(2))
  L.createtable(lines.len.cint, 0)
  for index, line in lines:
    L.pushstring(line)
    L.seti(-2, index + 1)
  1

proc signSide(L: PState; field: cstring): Option[SignLines] =
  if L.getfield(1, field) != TTABLE:
    L.pop()
    return
  let side = L.gettop()
  var lines: SignLines
  for index, line in lines.mpairs:
    if L.geti(side, index + 1) != TSTRING:
      L.pop(2)
      return
    line = L.toString(-1)
    L.pop()
  L.pop()
  some(lines)

proc luaLabelState(L: PState): cint {.cdecl.} =
  var state = labelUnknown
  if L.kind(1) == TTABLE: state = labelState(L.signSide("front"), L.signSide("back"), L.toString(2), L.toString(3))
  L.pushstring($state)
  1

proc registerChestLabels*(L: PState) =
  ## Share the observed stance decision with the label executor.
  L.register("nativeLabelStances", luaLabelStances)
  L.register("nativeLabelLines", luaLabelLines)
  L.register("nativeLabelState", luaLabelState)
