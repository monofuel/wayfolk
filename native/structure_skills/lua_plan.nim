## Decode the existing building plan table for the construction adapters.

import
  std/options,
  ../[lua53, lua_fields],
  building

proc footprint*(L: PState, index: cint): Footprint =
  ## Read the four world-coordinate edges of an existing site.
  Footprint(x0: L.intField(index, "x0").get(), x1: L.intField(index, "x1").get(),
    z0: L.intField(index, "z0").get(), z1: L.intField(index, "z1").get())

proc plan*(L: PState, index: cint): BuildingPlan =
  ## Keep observed and saved building plans on the same representation.
  Footprint(result) = L.footprint(index)
  result.floorY = L.intField(index, "floorY").get()
  result.height = L.intField(index, "height").get()
  result.doorX = L.intField(index, "doorX").get()
  result.doorZ = L.intField(index, "doorZ").get()
  result.door = L.textField(index, "door")
  result.planks = L.textField(index, "planks")
  result.log = L.textField(index, "log")
  result.material = L.optionalTextField(index, "material")
