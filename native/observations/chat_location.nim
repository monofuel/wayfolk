## Describe immediate terrain without inferring a cave or surface from base height alone.

import
  std/[options, strformat, strutils]

const
  SurfaceHint = "ABOVE GROUND on the surface (NOT in a cave—ignore any older cave messages)"
  CaveHintStart = "UNDERGROUND / IN A CAVE (Y="
  CaveHintEnd = ", below the surface—NOT on the surface at base)"
  TerrainCap = ["stone", "deepslate", "dirt", "grass_block", "gravel", "sand",
    "tuff", "calcite", "granite", "diorite", "andesite"]

proc terrainChatHint*(hint: string, y: float, homeY: Option[float], overhead: string): string =
  ## Replace the legacy height-only hint with current position and overhead evidence.
  let caveAt = hint.find(CaveHintStart)
  let caveEnd = if caveAt >= 0: hint.find(CaveHintEnd, caveAt + CaveHintStart.len) else: -1
  if SurfaceHint notin hint and caveEnd < 0: return hint

  let observation = if overhead in TerrainCap and
      (y <= -55 or (homeY.isSome and y <= homeY.get - 2)):
    "BELOW NATURAL GROUND under " & overhead & " at this position."
  elif overhead in ["air", "cave_air", "void_air"]:
    &"At Y={y:.1f} with air just above head height. Elevation alone cannot distinguish open terrain from a cave."
  elif overhead == "":
    &"At Y={y:.1f} with no current overhead observation."
  else:
    &"At Y={y:.1f} with {overhead} just above head height."
  let evidence = observation & " Use current terrain for location claims and ignore older cave or surface claims."
  result = if caveEnd >= 0:
    hint[0..<caveAt] & evidence & hint[caveEnd + CaveHintEnd.len..^1]
  else: hint
  result = result.replace(SurfaceHint, evidence)
