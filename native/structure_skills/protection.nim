## Compare recorded structures and cultivated ground with a proposed footprint.

import
  std/math,
  ./building

type
  LandUse* = enum
    buildingGround, roadGround, caneGround, farmGround
  SurveyPurpose* = enum
    newWork, workAtExistingSite, widenRoad, requestedFarm

proc margin*(purpose: SurveyPurpose, feature: LandUse): int =
  ## Retain the existing margins for new work, repair, and actual road widening.
  if purpose == widenRoad: return 0
  case feature
  of buildingGround: 2
  of farmGround: (if purpose == requestedFarm: 0 else: 2)
  of caneGround: 1
  of roadGround: ord(purpose in {newWork, requestedFarm})

proc containsColumn*(area: HorizontalBounds, x, z: float, margin: int): bool =
  ## Compare a single column including the specified horizontal buffer.
  let buffer = margin.float
  x >= area.x0 - buffer and x <= area.x1 + buffer and
    z >= area.z0 - buffer and z <= area.z1 + buffer

proc covers*(outer, inner: HorizontalBounds): bool =
  ## Decide if a lookup covers the complete requested footprint.
  outer.containsColumn(inner.x0, inner.z0, 0) and outer.containsColumn(inner.x1, inner.z1, 0)

proc wholeColumns*(area: HorizontalBounds): bool =
  ## Only the sparse integer lookup requires grid-aligned bounds.
  floor(area.x0) == area.x0 and floor(area.x1) == area.x1 and
    floor(area.z0) == area.z0 and floor(area.z1) == area.z1
