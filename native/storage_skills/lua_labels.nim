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
  L.pushRecord(L.readBox(1, 2).labelStances(chest, feet))
  1

proc registerChestLabels*(L: PState) =
  ## Share the observed stance decision with the label executor.
  L.register("nativeLabelStances", luaLabelStances)
