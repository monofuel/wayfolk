## Select the next layer and score standing positions for real placements.

import
  std/[options, sets, tables],
  ../[placement_skills, terrain_skills],
  building

type
  PendingLayer* = object
    indices*: seq[int]
    remaining*: int

proc pendingLayer*(blocks: Table[TerrainCell, string], cells: openArray[TerrainCell]): PendingLayer =
  ## Choose the lowest unfilled layer within the accepted blueprint.
  var lowest = int.high
  for index, cell in cells:
    if blocks.blueprintSolid(cell): continue
    inc result.remaining
    if cell.y < lowest:
      lowest = cell.y
      result.indices.setLen(0)
    if cell.y == lowest: result.indices.add index + 1

proc standKey*(stand: BuildingStand): string =
  ## Keep the same key used by the actor's failed reach and placement observations.
  $stand.x & "," & $stand.z & "," & $stand.h

proc standScore*(blocks: Table[TerrainCell, string], stand: BuildingStand, floorY: int,
    layer: openArray[TerrainCell], failed: HashSet[string], scaffolds: int, reach, crouchedEye: float64): int =
  ## Count placements with a real support and a clear ray from the hypothetical stance.
  if stand.h > scaffolds: return
  for y in floorY + 1..floorY + 2 + stand.h:
    if blocks.blueprintSolid((stand.x, y, stand.z)): return
  let
    feet = [stand.x.float + 0.5, (floorY + 1 + stand.h).float, stand.z.float + 0.5]
    eye = [feet[0], feet[1] + crouchedEye, feet[2]]
    cutoff = (reach + 1) * (reach + 1)
    prefix = stand.standKey & ":"
  let solid: SolidCell = proc(cell: TerrainCell): bool = blocks.blueprintSolid(cell)
  for cell in layer:
    let
      dx = cell.x.float + 0.5 - eye[0]
      dy = cell.y.float + 0.5 - eye[1]
      dz = cell.z.float + 0.5 - eye[2]
      distance = dx * dx + dy * dy + dz * dz
    if distance <= cutoff and not blocks.blueprintSolid(cell) and not feet.bodyOverlaps(cell) and
        (prefix & $cell.x & "," & $cell.y & "," & $cell.z) notin failed and
        placementFace(solid, eye, cell, reach, 0, visible = true, belowOnly = false).isSome:
      inc result
