## Preserve the upkeep retry fingerprint from typed observations.

import
  std/[algorithm, options, strutils],
  ./stock_read

type
  UpkeepResourceFacts* = object
    logs*, logTarget*, fuel*, seedTarget*: int
    planks*, torches*, cobble*, seeds*, quarryRemaining*: Option[int]
    matureWheat*, emptyWheat*, caneUpper*, sortable*, retained*, smeltable*: Option[int]
    farmWidth*, farmDepth*: Option[int]
    needsFurnace*, wheatMet*, caneMet*, expanding*, hasAxe*, hasHoe*: bool
    metalPending*, charcoalPending*: bool
    labelsDone*: Option[bool]
    fuelNeed*, owedSaplings*, blockedStumps*: int
    toolSummary*, buildings*: string
    blockedReason*, upkeepDue*: Option[string]
    carried*: seq[LoadedItemCount]

proc legacyValue[T](value: Option[T]): string =
  ## Old snapshots used the Lua text representation for missing observations.
  if value.isSome: $value.get() else: "nil"

proc upkeepFacts*(facts: UpkeepResourceFacts): string =
  ## Keep existing cooling and blocker comparisons stable across a native update.
  let
    cobble = if facts.needsFurnace: facts.cobble.legacyValue() else: "not needed for furnace setup"
    wheat = if facts.matureWheat.isSome:
        "mature wheat: " & facts.matureWheat.legacyValue() & "; empty farm cells: " & facts.emptyWheat.legacyValue()
      else: "wheat farm not fully observed"
    farmSize = if facts.farmWidth.isSome and facts.farmDepth.isSome:
        facts.farmWidth.legacyValue() & "x" & facts.farmDepth.legacyValue()
      else: "none"
    debt = if facts.blockedReason.isSome: " (" & facts.blockedReason.get() & ")" else: ""
  var carried: seq[string]
  for stack in facts.carried:
    carried.add stack.item & ":" & $stack.count
  carried.sort()
  [
    "Loaded logs: " & $facts.logs,
    "target: " & $facts.logTarget,
    "loaded planks: " & facts.planks.legacyValue(),
    "stored torches: " & facts.torches.legacyValue(),
    "loaded fuel: " & $facts.fuel,
    "stored cobble: " & cobble,
    "loaded seeds: " & facts.seeds.legacyValue(),
    "seed reserve target: " & $facts.seedTarget,
    "pending quarry pickup: " & facts.quarryRemaining.legacyValue(),
    "food reserve met: wheat=" & $facts.wheatMet & ", cane=" & $facts.caneMet,
    wheat,
    "cane upper blocks: " & facts.caneUpper.legacyValue(),
    "farm size: " & farmSize,
    "farm extension in progress: " & $facts.expanding,
    "labels done: " & facts.labelsDone.legacyValue(),
    "axe: " & $facts.hasAxe,
    "hoe: " & $facts.hasHoe,
    "tools: " & facts.toolSummary,
    "carried supplies: " & carried.join(","),
    "drop-off sortable items: " & facts.sortable.legacyValue(),
    "drop-off retained items: " & facts.retained.legacyValue(),
    "ordinary smelting input: " & facts.smeltable.legacyValue(),
    "pending metal batch: " & $facts.metalPending,
    "pending charcoal batch: " & $facts.charcoalPending,
    "fuel floor shortfall: " & $facts.fuelNeed,
    "owed saplings: " & $facts.owedSaplings,
    "blocked replant debt: " & $facts.blockedStumps & debt,
    "building upkeep due: " & facts.upkeepDue.legacyValue(),
    "buildings: " & facts.buildings
  ].join("; ")
