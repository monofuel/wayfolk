## Read the block's reported hazards without inferring missing observations.

import
  std/options,
  ../[lua53, lua_fields],
  ./observed_block

proc observedFlag(L: PState, index: cint, key: cstring): Option[bool] =
  if L.getfield(index, key) == TBOOLEAN: result = some(L.toBool(-1))
  L.pop()

proc readBreakObservation*(L: PState, index: cint): BreakObservation =
  if L.kind(index) == TTABLE:
    result = BreakObservation(blockName: L.textField(index, "block"),
      fluidAdjacent: L.observedFlag(index, "fluidAdjacent"), fallingAbove: L.observedFlag(index, "fallingAbove"),
      neighborsStable: L.observedFlag(index, "neighborsStable"), requiresTool: L.observedFlag(index, "requiresTool"))
