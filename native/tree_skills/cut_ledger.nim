## Bind the selected natural crown and inventory to one durable forestry cut.

import
  std/options,
  ./[crown, ground]

type
  ForestryCut* = object
    x*, y*, z*, height*, top*, logs*, saplings*: int
    species*, pass*, phase*: string
    cells*: seq[ObservedTrunk]
    hand*: Option[bool]

  ForestryPreparation* = object
    cut*: Option[ForestryCut]
    problem*: string

  ForestryTally* = object
    count*, total*, at*: int
    restarted*: bool

proc prepareForestryCut*(tree: RootedTree; pass, sapling: string; needed, available, logs, saplings: int;
    hand: Option[bool]): ForestryPreparation =
  ## Reserve the observed selected trunk only when its ordinary replant stock is available.
  if available < needed:
    result.problem = "need " & $needed & " " & sapling & " carried to replant before felling"
    return
  result.cut = some(ForestryCut(x: tree.x, y: tree.y, z: tree.z, height: tree.height, top: tree.top,
    species: tree.species, cells: tree.cells, pass: pass, logs: logs, saplings: saplings,
    phase: "cutting", hand: hand))

proc openingTrunkCount*(left: Option[int]): Option[int] =
  ## Require a fresh nonempty trunk read before the first journal entry.
  if left.get(0) > 0: left else: none(int)

proc forestryTally*(pass, previous: string; count, total, added, at: int): Option[ForestryTally] =
  ## A new pass resets its local count and retains the running lifetime total.
  if added <= 0: return
  let restarted = pass != previous
  some(ForestryTally(count: (if restarted: added else: count + added), total: total + added,
    at: at, restarted: restarted))
