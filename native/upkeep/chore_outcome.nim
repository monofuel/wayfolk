## Track the real outcomes of homestead work and recover its current status.

import std/options

type
  ChoreMetrics* = object
    completed*, blocked*, waits*: int
    lastChoice*: string
    lastTick*: int

  BlockedChore* = object
    choice*: string
    state*, delivery*, reason*: Option[string]
    tick*: int

  ChoreOutcome* = object
    metrics*: ChoreMetrics
    clearBlock*: bool
    blocker*: Option[BlockedChore]

  HomesteadRest* = object
    status*, report*: Option[string]
    newReport*: bool
    cycles*: int

proc choreOutcome*(previous: ChoreMetrics, choice, outcome: string, ok: bool, tick: int,
    state, delivery, reason: Option[string]): ChoreOutcome =
  ## A wait or a resolved shortage that requires no action does not earn completion.
  result.metrics = previous
  result.metrics.lastChoice = choice
  result.metrics.lastTick = tick
  if choice == "wait" or outcome == "not_needed": inc result.metrics.waits
  elif ok: inc result.metrics.completed
  else: inc result.metrics.blocked
  result.clearBlock = ok and choice != "wait"
  if not ok:
    result.blocker = some(BlockedChore(choice: choice, state: state, tick: tick, reason: reason,
      delivery: (if choice == "smelt_metals": delivery else: none(string))))

proc homesteadRest*(ok: bool, last: string, reason, previousReport: Option[string]): HomesteadRest =
  ## A recovered observation clears the old message even when no chore is needed.
  result.cycles = if ok and last != "wait": 1 else: 5
  if not ok:
    result.status = reason
    result.report = reason
    result.newReport = reason.isSome and reason != previousReport
  elif last == "wait":
    result.status = some("waiting for crops or useful work")
  else:
    result.status = some("base chore finished; checking again shortly")
