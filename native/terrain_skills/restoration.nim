## Plan recovery of the exact ground cell opened by an earlier action.

import
  std/options,
  ./pillars

type
  ExcavationDisposition* = enum
    unavailable, alreadyFilled, fillOpening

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
