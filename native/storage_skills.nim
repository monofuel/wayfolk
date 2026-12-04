## Choose destinations from the observed chests in the actor's current level.

import
  std/[algorithm, strutils],
  observations/queries

type
  ObservedChest* = object
    cell*: BlockPosition
    labels*: seq[string]

  RankedChest = object
    cell: BlockPosition
    rank: int
    distance: float64

proc labelRank(chest: ObservedChest, full, short: string): int =
  ## Prefer exact titles and then a title without an explicit " chest" suffix.
  result = 2
  for label in chest.labels:
    let actual = label.toLowerAscii()
    if actual == full: return 0
    if short != "" and actual == short: result = 1

proc chestDestinations*(chests: openArray[ObservedChest], x, y, z: float64,
    categoryLabel, requestedLabel: string): seq[BlockPosition] =
  ## Rank loaded chests by their observed titles and distance. A requested title is binding.
  let
    title = (if requestedLabel == "": categoryLabel else: requestedLabel).toLowerAscii()
    short = if requestedLabel != "" and title.endsWith(" chest"): title[0 ..< title.len - 6] else: ""
  var ranked: seq[RankedChest]
  for chest in chests:
    let rank = chest.labelRank(title, short)
    if requestedLabel != "" and rank == 2: continue
    let
      dx = chest.cell.x.float64 + 0.5 - x
      dy = chest.cell.y.float64 - y
      dz = chest.cell.z.float64 + 0.5 - z
    ranked.add RankedChest(cell: chest.cell, rank: rank, distance: dx * dx + dy * dy + dz * dz)
  ranked.sort(proc(a, b: RankedChest): int =
    ## Sort descriptive matches before using distance to break ties.
    result = cmp(a.rank, b.rank)
    if result == 0: result = cmp(a.distance, b.distance))
  for chest in ranked:
    if requestedLabel != "" and chest.rank != ranked[0].rank: break
    result.add chest.cell
