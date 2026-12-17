## Shared direction indices for the eight local movement sensors.

const CompassDirVecs* = [
  (0.0, 1.0), (-0.7071, 0.7071), (-1.0, 0.0), (-0.7071, -0.7071),
  (0.0, -1.0), (0.7071, -0.7071), (1.0, 0.0), (0.7071, 0.7071)
]

proc nearestCompassIdx*(dx, dz: float64): int =
  ## Map a horizontal direction vector (dx, dz) to the nearest 8-way compass bit index (0..7).
  var bestIdx = 0
  var bestDot = -2.0
  for i, d in CompassDirVecs:
    let dot = d[0] * dx + d[1] * dz
    if dot > bestDot:
      bestDot = dot
      bestIdx = i
  bestIdx
