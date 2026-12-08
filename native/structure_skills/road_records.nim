## Decode the original compact road format retained in settlement saves.

import
  std/[algorithm, options, sets, strutils, tables]

type
  RoadColumn* = tuple[x, z: int]

  SavedRoadTile* = object
    x*, y*, z*: int
    `block`*: string
    double*: Option[bool]

  RetainedRoadWork* = object
    destination*, state*: string
    progress*, width*: int

proc pendingRoadDestination*(homeKnown: bool, destinations: openArray[string],
    roads: openArray[RetainedRoadWork]): Option[string] =
  ## Resume a reached partial road before considering new work on known endpoints.
  if not homeKnown: return
  var byDestination: Table[string, RetainedRoadWork]
  for road in roads:
    discard byDestination.mgetOrPut(road.destination, road)
  var ordered = @destinations
  ordered.sort()
  for destination in ordered:
    let road = byDestination.getOrDefault(destination)
    if road.state == "building" and road.progress > 0: return some(destination)
  for destination in ordered:
    let road = byDestination.getOrDefault(destination)
    if road.state != "complete" or road.width != 2: return some(destination)

proc roadCoordinate(row: string, cursor: var int): int =
  ## Read one signed decimal coordinate without consuming the next field.
  let start = cursor
  if cursor < row.len and row[cursor] == '-': inc cursor
  let digits = cursor
  while cursor < row.len and row[cursor] in Digits: inc cursor
  if cursor == digits: raise newException(ValueError, "invalid road tile")
  row[start ..< cursor].parseInt()

proc readRoadTile(row: string, fallback: Option[string]): SavedRoadTile =
  ## Older rows inherit the block from the road; current rows carry a block per tile.
  var cursor = 0
  result.x = roadCoordinate(row, cursor)
  if cursor >= row.len or row[cursor] != ',': raise newException(ValueError, "invalid road tile")
  inc cursor
  result.y = roadCoordinate(row, cursor)
  if cursor >= row.len or row[cursor] != ',': raise newException(ValueError, "invalid road tile")
  inc cursor
  result.z = roadCoordinate(row, cursor)
  if cursor < row.len and row[cursor] == ',': inc cursor
  if cursor == row.len:
    if fallback.isNone: raise newException(ValueError, "road tile has no block")
    result.`block` = fallback.get()
  else:
    for i in cursor ..< row.len:
      if row[i] notin IdentChars: raise newException(ValueError, "invalid road tile")
    result.`block` = row[cursor .. ^1]

proc readRoadTiles*(segments: openArray[string], fallback: Option[string]): seq[SavedRoadTile] =
  ## Preserve route, shoulder and retained order, including repeated positions.
  for segment in segments:
    for row in segment.split(';'):
      if row.len > 0: result.add readRoadTile(row, fallback)

proc includeRoadTiles*(columns: var HashSet[RoadColumn]; tiles: openArray[SavedRoadTile]) =
  ## All lanes and retained surfaces occupy their columns at every grade.
  for tile in tiles: columns.incl (tile.x, tile.z)

proc columnKey*(column: RoadColumn): string =
  ## Keep the settlement occupancy map's coordinate format for Lua callers.
  $column.x & "," & $column.z

proc positionKey*(tile: SavedRoadTile): string =
  ## Address a saved full slab step using its original three-coordinate key.
  $tile.x & "," & $tile.y & "," & $tile.z

proc writeRoadTiles*(tiles: openArray[SavedRoadTile]): string =
  ## Preserve the published three-coordinate and material format and list order.
  var rows: seq[string]
  for tile in tiles: rows.add tile.positionKey() & "," & tile.`block`
  rows.join(";")
