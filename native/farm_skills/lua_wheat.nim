## Read the successfully observed region and saved footprint at the Lua boundary.

import
  std/options,
  ../[lua53, lua_fields, terrain_skills],
  ../terrain_skills/lua_box,
  ./wheat

proc luaWheatPlotStudy(L: PState): cint {.cdecl.} =
  if L.kind(1) != TTABLE or L.kind(2) != TTABLE or L.kind(3) != TTABLE:
    L.pushRecord(WheatPlotStudy())
    return 1
  let
    x0 = L.intField(3, "x0")
    x1 = L.intField(3, "x1")
    z0 = L.intField(3, "z0")
    z1 = L.intField(3, "z1")
    floorY = L.intField(3, "floorY")
  if x0.isNone or x1.isNone or z0.isNone or z1.isNone or floorY.isNone:
    L.pushRecord(WheatPlotStudy())
    return 1
  try:
    let plan = WheatPlot(x0: x0.get(), x1: x1.get(), z0: z0.get(), z1: z1.get(), floorY: floorY.get(),
      torchX: L.intField(3, "torchX").get(x0.get() + (x1.get() - x0.get()) div 2),
      torchZ: L.intField(3, "torchZ").get(z0.get() + (z1.get() - z0.get()) div 2))
    L.pushRecord(wheatPlotStudy(L.readBox(1, 2), plan))
  except ValueError:
    L.pushRecord(WheatPlotStudy())
  1

proc registerWheat*(L: PState) =
  L.register("nativeWheatPlotStudy", luaWheatPlotStudy)
