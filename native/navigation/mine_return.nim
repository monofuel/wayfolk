## Reconcile a retained mine exit with actual connected standing space.

import
  std/[math, options, sets],
  ../structure_skills/building,
  ../terrain_skills,
  passage_search

type
  MineSurvey* = object
    visited*: seq[TerrainCell]
    center*: Option[TerrainCell]
    indices*: Option[seq[int]]
    schema*, hops*: Option[int]

  MineSurveyRoute* = object
    indices*: seq[int]
    points*: seq[Feet]

proc mineSurveyRoute*(entrance: Feet, survey: MineSurvey, historyLimit: int): Option[MineSurveyRoute] =
  ## Coverage includes abandoned branches. Only the active reached prefix leads home.
  let cells = survey.visited
  if cells.len == 0 or cells[0] != (floor(entrance.x).int, floor(entrance.y + 0.5).int,
      floor(entrance.z).int):
    return
  var route: MineSurveyRoute
  if survey.indices.isSome:
    if survey.schema != some(1): return
    route.indices = survey.indices.get()
  else:
    # Old linear surveys can be restored only when all reached legs are present.
    if survey.schema.isSome or survey.hops.get(0) != cells.high: return
    for index, cell in cells:
      if index > 0 and abs(cell.y - cells[index - 1].y) > 12: return
      route.indices.add index + 1
  if route.indices.len notin 1 .. historyLimit or route.indices[0] != 1: return
  var
    seen: HashSet[int]
    previous: TerrainCell
  for index in route.indices:
    if index notin 1 .. cells.len or index in seen: return
    seen.incl index
    previous = cells[index - 1]
    if index == 1:
      route.points.add entrance
    else:
      route.points.add Feet(x: previous.x.float + 0.5, y: previous.y.float, z: previous.z.float + 0.5)
  if survey.center.get(previous) != previous or survey.center.isNone and cells.len > 1: return
  some(route)

proc distance(a, b: Feet): float =
  ## Use the actual block height when comparing routes out of a shaft.
  let (x, y, z) = (a.x - b.x, a.y - b.y, a.z - b.z)
  sqrt(x * x + y * y + z * z)

proc ascendingMineReturn*(passages: openArray[PassageCell], current, entrance: Feet,
    refused: openArray[Feet]): Option[Feet] =
  ## Select the closest connected uphill cell without reusing a refused leg.
  let limit = current.distance(entrance) - 0.5
  var best: tuple[distance: float, steps: int, key: string]
  for passage in passages:
    if passage.cell.y.float <= current.y + 0.5: continue
    let point = Feet(x: passage.cell.x.float + 0.5, y: passage.cell.y.float, z: passage.cell.z.float + 0.5)
    let score = point.distance(entrance)
    if score >= limit: continue
    var blocked = false
    for previous in refused:
      if point.distance(previous) < 1:
        blocked = true
        break
    if blocked: continue
    let rank = (score, passage.steps, passage.key)
    if result.isNone or rank < best:
      best = rank
      result = some(point)

proc mineReturnBaseFloor*(current: Feet, grounded: bool, footprint: Footprint,
    floorY: int): Option[TerrainCell] =
  ## Request the actual support only when the actor stands inside the retained base on its floor.
  let
    x = floor(current.x).int
    z = floor(current.z).int
  if grounded and footprint.inside(x, z) and abs(current.y - (floorY + 1).float) <= 0.6:
    some((x, floorY, z))
  else:
    none(TerrainCell)
