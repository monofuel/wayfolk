## Read the block's reported hazards without inferring missing observations.

import
  std/options,
  ../[lua53, lua_fields, lua_values],
  ./[observed_block, ore_kinds]

proc observedFlag(L: PState, index: cint, key: cstring): Option[bool] =
  if L.getfield(index, key) == TBOOLEAN: result = some(L.toBool(-1))
  L.pop()

proc readBreakObservation*(L: PState, index: cint): BreakObservation =
  if L.kind(index) == TTABLE:
    result = BreakObservation(blockName: L.textField(index, "block"),
      fluidAdjacent: L.observedFlag(index, "fluidAdjacent"), fallingAbove: L.observedFlag(index, "fallingAbove"),
      neighborsStable: L.observedFlag(index, "neighborsStable"), requiresTool: L.observedFlag(index, "requiresTool"))

proc observedNames(L: PState, index: cint; field: cstring): seq[string] =
  if L.getfield(index, field) == TTABLE:
    let names = L.absIndex(-1)
    var offset = 1
    while L.geti(names, offset) != TNIL:
      if L.kind(-1) == TSTRING: result.add L.toString(-1)
      L.pop()
      inc offset
    L.pop()
  L.pop()

proc readMineral(L: PState, index: cint): MineralObservation =
  if L.kind(index) == TTABLE:
    result = MineralObservation(blockName: L.textField(index, "block"), ore: L.boolField(index, "ore"),
      families: L.observedNames(index, "oreKinds"), drops: L.observedNames(index, "oreDrops"))

proc luaMiningMeasure(L: PState): cint {.cdecl.} =
  L.pushstring($miningMeasure(L.toString(1)))
  1

proc luaMiningBlockName(L: PState): cint {.cdecl.} =
  L.pushbool(miningBlockName(L.toString(1)))
  1

proc luaMineralResource(L: PState): cint {.cdecl.} =
  let seen = MineralObservation(blockName: L.textField(1, "block"), ore: L.boolField(1, "ore"))
  L.pushbool(seen.mineralResource)
  1

proc luaMatchesMiningRequest(L: PState): cint {.cdecl.} =
  let unit = if L.textField(1, "unit") == "blocks": minedBlocks else: minedItems
  L.pushbool(L.readMineral(2).matchesMiningRequest(L.textField(1, "item"), L.textField(1, "family"), unit))
  1

proc luaMiningLootItems(L: PState): cint {.cdecl.} =
  L.pushRecord(miningLootItems(L.observedNames(1, "oreDrops"), L.optionalTextField(1, "oreItem")))
  1

proc luaResourcePatterns(L: PState): cint {.cdecl.} =
  L.pushRecord(resourcePatterns(L.toString(1)))
  1

proc luaMatchesResourceInput(L: PState): cint {.cdecl.} =
  L.pushbool(L.readMineral(2).matchesResourceInput(L.toString(1), L.toBool(3)))
  1

proc registerMineralObservations*(L: PState) =
  ## Share the mineral selectors while preserving each actor's observed facts.
  L.register("nativeMiningMeasure", luaMiningMeasure)
  L.register("nativeMiningBlockName", luaMiningBlockName)
  L.register("nativeMineralResource", luaMineralResource)
  L.register("nativeMatchesMiningRequest", luaMatchesMiningRequest)
  L.register("nativeMiningLootItems", luaMiningLootItems)
  L.register("nativeResourcePatterns", luaResourcePatterns)
  L.register("nativeMatchesResourceInput", luaMatchesResourceInput)
