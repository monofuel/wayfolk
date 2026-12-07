## Split an observed area into bounded block queries without limiting its total span.

import
  std/options,
  ../terrain_skills

const SurveyTileEdge* = 16

type SurveyWindow* = object
  low*, high*: TerrainCell

proc nextSurveyWindow*(bounds: SurveyWindow, previous: Option[TerrainCell]): Option[SurveyWindow] =
  ## Advance one query in x, y, z order while preserving the requested bounds.
  let (low, high) = (bounds.low, bounds.high)
  if low.x > high.x or low.y > high.y or low.z > high.z: return
  var at = previous.get(low)
  if previous.isSome:
    at.z += SurveyTileEdge
    if at.z > high.z:
      at.z = low.z
      at.y += SurveyTileEdge
      if at.y > high.y:
        at.y = low.y
        at.x += SurveyTileEdge
  if at.x > high.x: return
  let edge = SurveyTileEdge - 1
  some(SurveyWindow(low: at,
    high: (min(at.x + edge, high.x), min(at.y + edge, high.y), min(at.z + edge, high.z))))

iterator surveyCells*(window: SurveyWindow): TerrainCell =
  ## Visit every physical cell whose cached observation this read replaces.
  for x in window.low.x..window.high.x:
    for y in window.low.y..window.high.y:
      for z in window.low.z..window.high.z:
        yield (x, y, z)

proc surveyCellKey*(cell: TerrainCell): string =
  ## Keep the established sparse-world key used by positioning and placement.
  $cell.x & "," & $cell.y & "," & $cell.z
