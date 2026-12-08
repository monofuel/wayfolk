## Plan recovery of the exact ground and scaffold cells changed by an earlier action.

import
  std/[algorithm, math, options, strutils, tables],
  ../[placement_skills, terrain_skills],
  ./pillars

type
  ExcavationReceipt* = object
    x*, y*, z*: int
    replacement*, reclaim*: Option[string]

  ExcavationDisposition* = enum
    unavailable, alreadyFilled, fillOpening

  ExcavationRefillRecovery* = enum
    waitForRefillObservation, finishRefillRecovery, retainExcavation

  ExcavationRestoration* = object
    disposition*: ExcavationDisposition
    cell*: PillarCell
    material*: string
    standingLevels*: seq[int]

proc excavationRestoration*(cell: PillarCell, replacement: string,
    observed: Option[string]): ExcavationRestoration =
  ## Keep any edit already filling the cell, and restore only observed air or snow.
  result.cell = cell
  if observed.isNone: return
  if observed.get() notin ["air", "snow"]:
    result.disposition = alreadyFilled
    return
  result.disposition = fillOpening
  result.material = if replacement.len > 0: replacement else: "dirt"
  result.standingLevels = @[cell.y, cell.y + 1, cell.y + 2]

proc excavationRefillRecovery*(disposition: ExcavationDisposition; reclaim: bool): ExcavationRefillRecovery =
  ## An observed filled floor can close the refill, but still-owned drops need reconciliation.
  case disposition
  of unavailable: waitForRefillObservation
  of alreadyFilled:
    if reclaim: retainExcavation else: finishRefillRecovery
  of fillOpening: retainExcavation

proc temporaryBlockMatches*(expected, observed: string, strict: bool): bool =
  ## Only ordinary soil cleanup accepts a placed dirt block that has grown grass.
  observed == expected or (not strict and expected == "dirt" and observed == "grass_block")

proc temporaryRecoveryStances*(survey: ObservedBox; target: TerrainCell; actor: Feet;
    eyeHeight, reach: float64): seq[PillarCell] =
  ## Rank supported stances with an observed ray to the retained block.
  let aim = [target.x.float + 0.5, target.y.float + 0.5, target.z.float + 0.5]
  let solid = proc(cell: TerrainCell): bool =
    cell.x notin survey.low.x..survey.high.x or cell.y notin survey.low.y..survey.high.y or
      cell.z notin survey.low.z..survey.high.z or
      not survey.blocks.getOrDefault(cell, "air").passableBody
  for dx in -2..2:
    for dz in -2..2:
      for dy in 0..3:
        let (x, y, z) = (target.x + dx, target.y + dy, target.z + dz)
        let below: TerrainCell = (x, y - 1, z)
        if below == target: continue
        let floor = survey.blocks.getOrDefault(below, "air")
        if floor.hazardous or floor.passableBody or floor.endsWith("_fence") or
            floor.endsWith("_wall") or floor.endsWith("_fence_gate"): continue
        if solid((x, y, z)) or solid((x, y + 1, z)): continue
        let eye = [x.float + 0.5, y.float + eyeHeight, z.float + 0.5]
        if solid.rayClear(eye, aim, target, reach - 0.15):
          result.add pillarCell(x, y, z)
  proc distance(cell: PillarCell): float =
    (cell.x.float + 0.5 - actor.x)^2 + (cell.z.float + 0.5 - actor.z)^2 + 4 * (cell.y.float - actor.y)^2
  result.sort(proc(a, b: PillarCell): int = cmp(distance(a), distance(b)))
