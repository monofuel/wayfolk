## Decide which observed crafting tables to keep, approach or try next.

import
  std/[math, options, tables],
  ../crafting_skills,
  ../observations/queries

type
  TableObservation* = object
    present*: Option[bool]
    forget*: bool

  StationRecovery* = enum
    stationConfirmed, stationRetry, stationUnconfirmed

  RequestFieldTable* = object
    retained*, placed*, pending*: bool

  RequestTablePreparation* = enum
    tryObservedTable, requestTableReady, prepareFieldTable,
    requestTableUnavailable, retainedTableUnreachable

  RequestTableRecoveryStep* = enum
    refreshTableSupplies, approachPreparedTable, fieldTableStillPending

  TableChoice* = object
    cell*: Option[BlockPosition]
    remember*: bool

  StationSurveyWindow* = object
    x0*, y0*, z0*, x1*, y1*, z1*: int

const
  StationSurveyRadius = 3
  RequestTablePreparationPasses = 2

proc stationSurveyWindow*(x, y, z: float64): StationSurveyWindow =
  ## Use the actor's block column and the existing immediate placement survey.
  let
    blockX = floor(x).int
    blockY = floor(y + 0.05).int
    blockZ = floor(z).int
  StationSurveyWindow(x0: blockX - StationSurveyRadius, y0: blockY - 1,
    z0: blockZ - StationSurveyRadius, x1: blockX + StationSurveyRadius,
    y1: blockY + 2, z1: blockZ + StationSurveyRadius)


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

proc prepareRequestTable*(kind: string; field: RequestFieldTable; walkFailed, tool: bool;
    observedReady: Option[bool]): RequestTablePreparation =
  ## Try the observed workshop path before admitting a request's own field table.
  if not field.retained:
    if observedReady.isNone: return tryObservedTable
    if observedReady.get(): return requestTableReady
  if kind != "craft" and not tool: return requestTableUnavailable
  if walkFailed and field.placed: return retainedTableUnreachable
  prepareFieldTable

proc requestTableRecoveryStep*(field: RequestFieldTable, completedPasses: int): RequestTableRecoveryStep =
  ## Refresh once before trying a different route, and revisit unfinished field work at most once.
  if completedPasses > 0 and (not field.retained or field.placed): return approachPreparedTable
  if completedPasses >= RequestTablePreparationPasses: return fieldTableStillPending
  refreshTableSupplies

proc resumeRequestTable*(field: RequestFieldTable, tool: bool): bool =
  ## Resume an already-staged tool prerequisite before its recipe tries to approach a table.
  tool and field.retained and field.pending

proc recoverStation*(item, observed: string, settled, pending: bool,
                     before, carried: int64): StationRecovery =
  ## A saved placement is reusable only when its current block or exact debit confirms it.
  if item == "": return stationUnconfirmed
  if settled:
    if observed == item: return stationConfirmed
    return stationUnconfirmed
  if not pending: return stationRetry
  case workstationPlacement(item, observed, before, carried)
  of wpConfirmed: stationConfirmed
  of wpUnchanged: stationRetry
  of wpUnknown: stationUnconfirmed

proc settleStation*(item, observed: string; target, settled, pending: Option[BlockPosition];
    before, carried: int64): StationRecovery =
  ## Settle only the retained world cell and its own ordinary item receipt.
  if target.isNone or (settled.isSome and settled != target) or (pending.isSome and pending != target):
    return stationUnconfirmed
  recoverStation(item, observed, settled.isSome, pending.isSome, before, carried)

proc stationPlacementReady*(target, fixedCell: Option[BlockPosition]; before: int64): bool =
  ## Record the chosen game position and positive ordinary baseline before issuing a placement.
  target.isSome and before > 0 and (fixedCell.isNone or fixedCell == target)

proc stationReserves*(prior, additional: Table[string, int]): Table[string, int] =
  ## Keep previously committed ingredients while setting only this placement's new hold.
  result = prior
  for item, quantity in additional:
    result.mgetOrPut(item, 0) += quantity
