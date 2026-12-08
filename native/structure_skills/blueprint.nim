## Select the next layer and score standing positions for real placements.

import
  std/[options, sets, tables],
  ../[placement_skills, terrain_skills],
  ./[building, placement]

type
  PendingLayer* = object
    indices*: seq[int]
    remaining*: int

  PlacementOffer* = object
    index*: int
    key*: string

  BlueprintProgress* = object
    active*: int
    stance*: string
    failed*, unreachable*: Table[string, bool]

  BlueprintStandOutcome* = object
    active*: Option[int]
    stance*, unreachable*: Option[string]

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

proc sameBlueprintGeometry*(first, second: Table[TerrainCell, string]): bool =
  ## Compare observed blocks independent of their order in either host table.
  first == second

proc blueprintStandOutcome*(stand: BuildingStand, index: int, walked, climbed: bool): BlueprintStandOutcome =
  ## Keep the walked stance identity and record a failed approach or incomplete climb.
  let key = stand.standKey
  if walked:
    result.active = some(index)
    result.stance = some(key)
  if not walked or not climbed:
    result.unreachable = some(key)

proc placementKey(stance: string, cell: TerrainCell): string =
  ## Match the rejected-at-this-stance key across planning and physical placement.
  stance & ":" & $cell.x & "," & $cell.y & "," & $cell.z

proc immediatePlacement*(blocks: Table[TerrainCell, string], cells: openArray[TerrainCell],
    actor: Feet, stance: string, rejected: HashSet[string], reach, eyeHeight: float): Option[PlacementOffer] =
  ## Select the first supported lowest-layer cell for the actor's actual pose.
  let solid: SolidCell = proc(cell: TerrainCell): bool = blocks.blueprintSolid(cell)
  for index in pendingLayer(blocks, cells).indices:
    let
      cell = cells[index - 1]
      key = placementKey(stance, cell)
    if key notin rejected and solid.canPlaceStructure(actor, cell, eyeHeight, reach, visible = false):
      return some(PlacementOffer(index: index, key: key))

proc standScore*(blocks: Table[TerrainCell, string], stand: BuildingStand, floorY: int,
    layer: openArray[TerrainCell], failed: HashSet[string], scaffolds: int, reach, crouchedEye: float64): int =
  ## Count placements with a real support and a clear ray from the hypothetical stance.
  if stand.h > scaffolds: return
  for y in floorY + 1..floorY + 2 + stand.h:
    if blocks.blueprintSolid((stand.x, y, stand.z)): return
  let
    feet = Feet(x: stand.x.float + 0.5, y: (floorY + 1 + stand.h).float, z: stand.z.float + 0.5)
    cutoff = (reach + 1) * (reach + 1)
    key = stand.standKey
  let solid: SolidCell = proc(cell: TerrainCell): bool = blocks.blueprintSolid(cell)
  for cell in layer:
    let
      dx = cell.x.float + 0.5 - feet.x
      dy = cell.y.float + 0.5 - (feet.y + crouchedEye)
      dz = cell.z.float + 0.5 - feet.z
      distance = dx * dx + dy * dy + dz * dz
    if distance <= cutoff and not blocks.blueprintSolid(cell) and placementKey(key, cell) notin failed and
        solid.canPlaceStructure(feet, cell, crouchedEye, reach):
      inc result
