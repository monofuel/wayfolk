## Shared exclusion geometry for authored plots and terrain suggestions.

import
  std/[json, math, options, strutils],
  ./mine_types

const
  PlotClearance* = 1
  MaxOriginalSide = 11
  WorldEdge = 30_000_000

proc footprint*(origin: BlockPos, width, depth: int): BaseHull =
  ## Return the inclusive horizontal bounds of a rotated build.
  BaseHull(minX: origin.x, minZ: origin.z,
    maxX: origin.x + width - 1, maxZ: origin.z + depth - 1)

proc overlappingBuilding*(origin: BlockPos, width, depth: int,
    buildings: openArray[BaseHull]): Option[BaseHull] =
  ## Return the first completed footprint that overlaps the requested plot.
  let plot = footprint(origin, width, depth)
  for site in buildings:
    if plot.minX <= site.maxX + PlotClearance and plot.maxX >= site.minX - PlotClearance and
        plot.minZ <= site.maxZ + PlotClearance and plot.maxZ >= site.minZ - PlotClearance:
      return some(site)

proc overlapsBuilding*(origin: BlockPos, width, depth: int,
    buildings: openArray[BaseHull]): bool =
  ## Give each completed footprint one clear block on every side.
  overlappingBuilding(origin, width, depth, buildings).isSome

proc coordinate(node: JsonNode, limit: int, value: var int): bool =
  ## Accept map coordinates also written back by Lua as integral floats.
  if node.isNil: return false
  case node.kind
  of JInt:
    if node.getBiggestInt() notin -limit..limit: return false
    value = node.getInt()
  of JFloat:
    let f = node.getFloat()
    if f notin -limit.float..limit.float or f != floor(f): return false
    value = f.int
  else: return false
  true

proc completedFootprints*(memory: JsonNode): seq[BaseHull] =
  ## Read verified dimensions and conservatively cover older original-build landmarks.
  var originals: seq[tuple[kind: string, x, z: int]]
  for key in ["buildings", "originalPlots"]:
    let rows = memory{"basePlan", key}
    if rows.isNil or rows.kind != JArray: continue
    for row in rows:
      var x, z, w, d: int
      if coordinate(row{"x"}, WorldEdge, x) and coordinate(row{"z"}, WorldEdge, z) and
          coordinate(row{"w"}, 64, w) and coordinate(row{"d"}, 64, d) and w > 0 and d > 0:
        result.add footprint((x, 0, z), w, d)
        if key == "originalPlots": originals.add (row{"kind"}.getStr(), x, z)

  let landmarks = memory{"built_landmarks"}
  if landmarks.isNil or landmarks.kind != JArray: return
  for row in landmarks:
    let kind = row{"kind"}.getStr()
    if not kind.startsWith("ascii:"): continue
    var x, z: int
    if not coordinate(row{"x"}, WorldEdge, x) or not coordinate(row{"z"}, WorldEdge, z): continue
    if (kind, x, z) notin originals:
      # Older landmarks kept the origin, but not the rotated width and depth.
      result.add footprint((x, 0, z), MaxOriginalSide, MaxOriginalSide)

proc buildOriginSignHint*(bx, bz, x, y, z: int, maxHoriz = 24): string =
  ## Suggest a sign-flipped origin when the requested build site mirrors across the bot.
  let flipX = abs(x - bx) > maxHoriz * 2 and abs(-x - bx) <= maxHoriz and abs(bx) >= 20 and abs(-x - bx) < abs(bx)
  let flipZ = abs(z - bz) > maxHoriz * 2 and abs(-z - bz) <= maxHoriz and abs(bz) >= 20 and abs(-z - bz) < abs(bz)
  if flipX or flipZ:
    let sx = if flipX: -x else: x
    let sz = if flipZ: -z else: z
    return " Check +/- sign on X/Z (your X=" & $bx & ", Z=" & $bz & "). Did you mean (" & $sx & "," & $y & "," & $sz & ")?"
  ""
