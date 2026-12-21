## Correct the base-height chat hint when the live snapshot observes a cave ceiling.

import
  std/[options, strutils]

const
  SurfaceHint = "ABOVE GROUND on the surface (NOT in a cave—ignore any older cave messages)"
  TerrainCap = ["stone", "deepslate", "dirt", "grass_block", "gravel", "sand",
    "tuff", "calcite", "granite", "diorite", "andesite"]

proc terrainChatHint*(hint: string, y: float, homeY: Option[float], overhead: string): string =
  ## A near-base elevation alone must not override a natural ceiling observed above the actor.
  if overhead notin TerrainCap or (y > -55 and (homeY.isNone or y > homeY.get - 2)):
    return hint
  hint.replace(SurfaceHint,
    "BELOW NATURAL GROUND under " & overhead & " at this position. Ignore older location claims.")
