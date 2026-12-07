## Preserve the observed height and remaining blocks of every selected trunk column.

import
  std/[algorithm, options, sets, tables],
  ../[terrain_skills, tree_skills]

type
  ObservedTrunk* = object
    x*, y*, z*, top*: int

  CrownProfile* = object
    top*, height*, logCount*, leafCount*: int
    cells*: seq[ObservedTrunk]

  CrownBlockRead* = enum crownUnrequested, crownUnavailable, crownLog, crownEnd

  CrownColumnRead* = object
    top*: Option[int]
    next*: Option[TreeCell]
    unknown*: bool

  ClientCrownRead* = object
    next*: Option[TreeCell]
    profile*: Option[CrownProfile]
    problem*: string

  TrunkState* = enum
    trunkClear = "clear"
    trunkStanding = "standing"
    trunkPartial = "partial"

  RetainedCutRead* = enum
    cutUnknown, cutPickup, cutPresent, cutChanged

  ForestryCutAction* = enum
    retainForestryCut, releaseUntouchedTree, recordFelledTree

  ForestryCutResolution* = object
    action*: ForestryCutAction
    problem*: Option[string]

proc trunkState*(left: int, original: Option[int]): TrunkState =
  ## Compare the currently observed trunk with this cut's own baseline.
  if left == 0: trunkClear
  elif original == some(left): trunkStanding
  else: trunkPartial

proc forestryCutResolution*(left, original: Option[int]; base: TreeCell; cleanup, hand: bool;
    blocker: Option[string]): ForestryCutResolution =
  ## Settle the recorded tree only after its observed trunk and temporary work agree.
  if cleanup:
    return ForestryCutResolution(action: retainForestryCut, problem: blocker)
  let handProblem = if hand: blocker else: none(string)
  if left.isNone:
    return ForestryCutResolution(action: retainForestryCut,
      problem: some(handProblem.get("cannot confirm the felled trunk")))
  case trunkState(left.get(), original)
  of trunkClear:
    ForestryCutResolution(action: recordFelledTree)
  of trunkStanding:
    ForestryCutResolution(action: releaseUntouchedTree,
      problem: some(handProblem.get("could not fell the tree")))
  of trunkPartial:
    ForestryCutResolution(action: retainForestryCut,
      problem: some(handProblem.get("the tree at " & $base.x & " " & $base.z & " is only partly felled")))

proc retainedCutRead*(expected: string, seen: Option[string], axis: string, attempted: bool): RetainedCutRead =
  ## Settle an interrupted exact cell before allowing another log to be hit.
  if seen.isNone: cutUnknown
  elif seen.get() == "air" and attempted: cutPickup
  elif seen.get() == expected and axis == "y": cutPresent
  else: cutChanged

proc profileCrown*(tree: TreeCrown): CrownProfile =
  ## Summarize the identified columns without assuming that their caps are level.
  result.top = tree.base.y - 1
  for column in tree.columns:
    let top = column.top.get(tree.top)
    if top < column.base.y: continue
    result.top = max(result.top, top)
    result.logCount += top - column.base.y + 1
    result.cells.add ObservedTrunk(x: column.base.x, y: column.base.y, z: column.base.z, top: top)
  result.height = result.top - tree.base.y + 1

proc readCrownColumn*(base: TreeCell, highest, minimumHeight: int,
    observe: proc(cell: TreeCell): CrownBlockRead): CrownColumnRead =
  ## Confirm a contiguous trunk only when its terminating cell has been observed.
  for y in base.y..highest:
    let cell = TreeCell(x: base.x, y: y, z: base.z)
    case observe(cell)
    of crownLog: discard
    of crownEnd:
      if y - base.y >= minimumHeight: result.top = some(y - 1)
      return
    of crownUnavailable:
      result.unknown = true
      return
    of crownUnrequested:
      result.next = some(cell)
      return

proc clientCrownRead*(tree: TreeCrown,
    observe: proc(cell: TreeCell): CrownBlockRead): ClientCrownRead =
  ## Request a missing client block or report the independently verified trunk caps.
  const MaxObservedColumnHeight = 16
  var crown = tree
  let minimumHeight = if crown.columns.len > 1: 2 else: 1
  for column in crown.columns.mitems:
    let read = readCrownColumn(column.base, tree.base.y + MaxObservedColumnHeight - 1, minimumHeight, observe)
    if read.next.isSome: return ClientCrownRead(next: read.next)
    if read.unknown:
      return ClientCrownRead(problem: "The top of this tree is outside the observed area.")
    if read.top.isNone:
      return ClientCrownRead(problem: "I could not verify the whole rooted trunk.")
    column.top = read.top
  ClientCrownRead(profile: some(crown.profileCrown()))

proc observeCrown*(tree: var TreeCrown, survey: ObservedBox, log: string): bool =
  ## Read all rooted columns within a complete sparse region, including each terminating cell.
  for column in tree.columns.mitems:
    let (x, y, z) = (column.base.x, column.base.y, column.base.z)
    if x notin survey.low.x..survey.high.x or z notin survey.low.z..survey.high.z or y < survey.low.y:
      return false
    let read = readCrownColumn(column.base, survey.high.y, 1, proc(cell: TreeCell): CrownBlockRead =
      if survey.blocks.getOrDefault((cell.x, cell.y, cell.z)) == log: crownLog else: crownEnd)
    if read.top.isNone: return false
    column.top = read.top
  true

proc countCrownLeaves*(survey: ObservedBox, log: string): int =
  ## Count the recognized foliage in the existing tree survey.
  let foliage = treeFoliage(log)
  for blockName in survey.blocks.values:
    if blockName in foliage: inc result

proc trunkCells*(tree: TreeCrown, topFirst: bool): seq[TreeCell] =
  ## Lay out the retained footprint without broadening it to other same-species logs.
  for column in tree.columns:
    let top = column.top.get(tree.top)
    if topFirst:
      for y in countdown(top, column.base.y): result.add TreeCell(x: column.base.x, y: y, z: column.base.z)
    else:
      for y in column.base.y..top: result.add TreeCell(x: column.base.x, y: y, z: column.base.z)

proc trunkBounds*(tree: TreeCrown): tuple[low, high: TerrainCell] =
  ## Bound a fresh block query tightly around the retained columns and their individual caps.
  result = ((tree.base.x, tree.base.y, tree.base.z), (tree.base.x, tree.base.y, tree.base.z))
  for column in tree.columns:
    result.low.x = min(result.low.x, column.base.x)
    result.low.y = min(result.low.y, column.base.y)
    result.low.z = min(result.low.z, column.base.z)
    result.high.x = max(result.high.x, column.base.x)
    result.high.y = max(result.high.y, column.top.get(tree.top))
    result.high.z = max(result.high.z, column.base.z)

proc remainingLogs*(tree: TreeCrown, survey: ObservedBox, log: string): seq[TreeHit] =
  ## Return only matching blocks in the confirmed trunk, from lower to higher cuts.
  for point in tree.trunkCells(false):
    if survey.blocks.getOrDefault((point.x, point.y, point.z)) == log:
      result.add TreeHit(cell: point, blockName: log)
  result.sort(proc(a, b: TreeHit): int = cmp(a.cell.y, b.cell.y))

proc localTrunkLogs*(observed: openArray[TreeHit], base: TreeCell, supports: HashSet[string]): seq[TreeHit] =
  ## Preserve the original local log scope while the actor owns the climb supports.
  for hit in observed:
    let cell = hit.cell
    if abs(cell.x - base.x) <= 1 and abs(cell.z - base.z) <= 1 and cell.y >= base.y and
        ($cell.x & "," & $cell.y & "," & $cell.z) notin supports:
      result.add hit
  result.sort(proc(a, b: TreeHit): int = cmp(a.cell.y, b.cell.y))
