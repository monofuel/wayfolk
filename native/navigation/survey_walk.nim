## Plan and group a walking recovery from the terrain the actor actually read.

import
  std/[math, options, tables],
  ../[navigation, terrain_skills],
  ../terrain_skills/survey_windows,
  ./local_walk

type
  SurveyWalkPoint* = object
    x*, z*: float

  SurveyWalkCell* = object
    x*, y*, z*: int

  SurveyWalkBox* = object
    low*, high*: SurveyWalkCell

  SurveyWalkWindow* = object
    onward*: Option[SurveyWalkPoint]
    bounds*: SurveyWalkBox
    pieces*: seq[SurveyWalkBox]

  SurveyWalkLeg* = object
    target*: SurveyWalkCell
    clear*: seq[SurveyWalkCell]
    ticks*: int

  SurveyWalkCourse* = object
    legs*: seq[SurveyWalkLeg]
    climb*, rawSteps*, lastY*: int

const
  MaxRecoverySpan = 24
  OnwardLegSpan = 20
  SurveyPieceCount* = 4
  RecoveryFloorDepth = 4
  TicksPerRecoveryStep = 160

proc surveyCell(point: RouteCell): SurveyWalkCell =
  ## Name the saved coordinates at the Lua boundary.
  SurveyWalkCell(x: point.x, y: point.y, z: point.z)

proc surveyWalkWindow*(actor: Feet, x, z: float): SurveyWalkWindow =
  ## Keep each observation small while preserving the original destination.
  let span = max(abs(x - actor.x), abs(z - actor.z))
  if span > MaxRecoverySpan:
    result.onward = some(SurveyWalkPoint(x: actor.x + (x - actor.x) * OnwardLegSpan / span,
      z: actor.z + (z - actor.z) * OnwardLegSpan / span))
    return
  let
    x0 = floor((actor.x + x) / 2).int - SurveyTileEdge
    z0 = floor((actor.z + z) / 2).int - SurveyTileEdge
    y0 = floor(actor.y).int - RecoveryFloorDepth
    edge = SurveyTileEdge - 1
    horizontalOffset = SurveyTileEdge + edge
    bounds = SurveyWindow(low: (x0, y0, z0), high: (x0 + horizontalOffset, y0 + edge, z0 + horizontalOffset))
  result.bounds = SurveyWalkBox(low: surveyCell(bounds.low), high: surveyCell(bounds.high))
  var piece = nextSurveyWindow(bounds, none(TerrainCell))
  while piece.isSome:
    let window = piece.get()
    result.pieces.add SurveyWalkBox(low: surveyCell(window.low), high: surveyCell(window.high))
    piece = nextSurveyWindow(bounds, some(window.low))

proc surveyWalkCourse*(terrain: var Terrain, farm: Option[WalkExclusion], start: RouteCell,
    x, z, distance: float; dirt: int): SurveyWalkCourse =
  ## Find supported legs, keeping protected crop columns out of the path.
  if farm.isSome:
    let area = farm.get()
    for px in max(terrain.low.x, area.x0) .. min(terrain.high.x, area.x1):
      for pz in max(terrain.low.z, area.z0) .. min(terrain.high.z, area.z1):
        for py in terrain.low.y .. terrain.high.y:
          terrain.blocks[(px, py, pz)] = "bedrock"
          terrain.preferred.del((px, py, pz))
  let route = planRoute(terrain, start, x, z, clamp(distance - sqrt(0.5), 0.15, 4), dirt)
  if route.steps.len == 0: return
  result.climb = route.climb
  result.rawSteps = route.steps.len
  result.lastY = route.steps[^1].cell.y
  var index = 0
  while index < route.steps.len:
    let step = route.steps[index]
    var last = index
    if step.clear.len == 0 and index + 1 < route.steps.len:
      let
        next = route.steps[index + 1].cell
        dx = next.x - step.cell.x
        dz = next.z - step.cell.z
      if next.y == step.cell.y and abs(dx) + abs(dz) == 1:
        while last + 1 < route.steps.len:
          let
            at = route.steps[last].cell
            following = route.steps[last + 1]
          if following.cell.y != step.cell.y or following.cell.x - at.x != dx or
              following.cell.z - at.z != dz or following.clear.len > 0: break
          inc last
    var leg = SurveyWalkLeg(target: route.steps[last].cell.surveyCell(),
      ticks: TicksPerRecoveryStep * (last - index + 1))
    for cell in step.clear: leg.clear.add cell.surveyCell()
    result.legs.add leg
    index = last + 1
