## Plan execution metadata for an already accepted request.

import
  std/options

type
  WorkEntry* = enum
    noWork, recoverFood, runWork

  WorkStart* = object
    entry*: WorkEntry
    resetMineSegment*, returnFromMine*: bool

  WorkOutcome* = object
    status*: string
    reason*: Option[string]
    retryAt*, blockedAt*: Option[int]

proc acceptedWorkStart*(present: bool, kind, status: string, recoverFoodOnly: bool): WorkStart =
  ## Choose whether to begin work or only settle a held food transfer in idle mode.
  if not present: return
  if recoverFoodOnly: return WorkStart(entry: recoverFood)
  if status in ["done", "parked", "cancelled"]: return
  WorkStart(entry: runWork, resetMineSegment: kind == "mine_ore" and status != "working",
    returnFromMine: kind in ["craft", "iron_pickaxe", "torches", "smelt_iron", "survival", "wood", "pasture", "portal"])

proc acceptedWorkOutcome*(completed: bool, reason: Option[string], tick, retryDelay: int): WorkOutcome =
  ## Record the adapter's actual outcome and retain the job's existing retry interval.
  result.reason = reason
  if completed:
    result.status = "done"
  else:
    result.status = "blocked"
    result.blockedAt = some(tick)
    result.retryAt = some(tick + retryDelay)
