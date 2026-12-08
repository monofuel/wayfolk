## Bind the shared workshop wood budget to the actor's observed counts.

import
  std/options,
  ../[lua53, lua_fields],
  ../storage_skills/supply,
  ./[lua_wire, workshop_wood]

proc luaWorkshopShortfall(L: PState): cint {.cdecl.} =
  ## Preserve unknown carried stock and compute the remaining amount of known ordinary stock.
  if L.kind(2) != TNUMBER: L.pushnil()
  else: L.pushRecord(materialShortfall(L.toInt(1).int, L.toInt(2).int, 0))
  1

proc luaWorkshopWoodStep(L: PState): cint {.cdecl.} =
  ## Plan the next actual craft and the quantities that its later recipes still need.
  let index = L.toInt(2).int
  if L.geti(1, index) != TTABLE:
    L.pushnil()
    return 1
  let step = L.readCraftStep(-1)
  L.pushRecord(workshopWoodStep(L.toString(3), step, L.readCraftSteps(1, index + 1), L.toInt(4).int))
  1

proc luaWorkshopWoodFloor(L: PState): cint {.cdecl.} =
  ## Combine the latest reserve read with the protected log and planned future ingredients.
  let item = L.toString(1)
  let future = if L.kind(5) == TTABLE: L.intField(5, item.cstring).get(0) else: 0
  L.pushinteger(workshopWoodFloor(item, L.toString(3), L.toInt(2).int, L.toInt(4).int, future))
  1

proc luaWorkshopFenceItem(L: PState): cint {.cdecl.} =
  ## Validate the recorded item before passing it to the ordinary workshop.
  L.pushbool(L.kind(1) == TSTRING and workshopFenceItem(L.toString(1)))
  1

proc registerWorkshopWood*(L: PState) =
  ## Install the shared wood and ordinary stock queries used by the workshop adapter.
  L.register("nativeWorkshopShortfall", luaWorkshopShortfall)
  L.register("nativeWorkshopWoodStep", luaWorkshopWoodStep)
  L.register("nativeWorkshopWoodFloor", luaWorkshopWoodFloor)
  L.register("nativeWorkshopFenceItem", luaWorkshopFenceItem)
