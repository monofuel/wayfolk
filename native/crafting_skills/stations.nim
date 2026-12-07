## Decide which observed crafting tables to keep, approach or try next.

import
  std/options,
  ../observations/queries

type
  TableObservation* = object
    present*: Option[bool]
    forget*: bool

  TableChoice* = object
    cell*: Option[BlockPosition]
    remember*: bool

proc tableObservation*(cell, remembered: Option[BlockPosition], blockName: Option[string]): TableObservation =
  ## An unknown read preserves a remembered table as a navigation hint.
  if cell.isNone or blockName.isNone: return
  result.present = some(blockName.get() == "crafting_table")
  result.forget = not result.present.get() and cell == remembered

proc chooseTable*(remembered: Option[BlockPosition], unreadable: bool,
                  found: openArray[BlockPosition]): TableChoice =
  ## Prefer a fresh candidate over an unreadable hint after checking the remembered cell.
  if found.len > 0:
    result = TableChoice(cell: some(found[0]), remember: true)
  elif unreadable:
    result.cell = remembered

proc alternateTables*(preferred: Option[BlockPosition], found: openArray[BlockPosition]): seq[BlockPosition] =
  ## Preserve the observed nearest-first order without retrying the failed cell.
  for cell in found:
    if some(cell) != preferred and cell notin result:
      result.add cell
