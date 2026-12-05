## Select and budget roadside torch posts from road geometry and actual blocks.

import
  std/[options, tables],
  ../terrain_skills,
  ./[building, road_records, survey]

type
  LightingRoad* = object
    id*, state*: string
    width*: int
    lit*: bool

  RoadPost* = object
    x*, y*, z*: int

  RoadPostRead* = object
    plannedFence*, fence*, lamp*: string

  PostFenceNeed* = object
    item*: string
    count*: int

  RoadLightNeeds* = object
    fences*: seq[PostFenceNeed]
    torches*: int
    reason*: string

const
  LightStride = 6
  TorchLight = 14

proc pendingLighting*(roads: openArray[LightingRoad]): Option[string] =
  ## A finished two-lane road can be lit while another road is under construction.
  for road in roads:
    if road.state == "complete" and road.width == 2 and not road.lit and
        (result.isNone or road.id < result.get()):
      result = some(road.id)

proc roadLightAnchors*(road: openArray[SavedRoadTile]): seq[RoadPost] =
  ## Keep the endpoints and the established spacing along the retained lane order.
  for i, tile in road:
    if i == 0 or (i + 1) mod LightStride == 0 or i == road.high:
      result.add RoadPost(x: tile.x, y: tile.y, z: tile.z)

proc existingLightPost*(anchor: RoadPost, posts: openArray[RoadPost]): Option[int] =
  ## The torch's light cannot reach across a larger Manhattan distance, even in open air.
  for i, post in posts:
    let (dx, dz) = (abs(post.x - anchor.x), abs(post.z - anchor.z))
    if dx * dx + dz * dz <= 25 and dx + abs(post.y - anchor.y) + dz < TorchLight:
      return some(i + 1)

proc roadLightSites*(box: ObservedBox, anchor: RoadPost): seq[RoadPost] =
  ## Offer only surveyed support and headroom beside the road.
  let y = anchor.y
  for (dx, dz) in [(0, 1), (0, -1), (1, 0), (-1, 0)]:
    let (x, z) = (anchor.x + dx, anchor.z + dz)
    if x notin box.low.x..box.high.x or z notin box.low.z..box.high.z or
        y < box.low.y or y + 3 > box.high.y:
      continue
    if box.blocks.getOrDefault((x, y, z)).naturalFloor and
        box.blocks.getOrDefault((x, y + 1, z)).replaceableSite and
        box.blocks.getOrDefault((x, y + 2, z)).replaceableSite and
        box.blocks.getOrDefault((x, y + 3, z)).replaceableSite:
      result.add RoadPost(x: x, y: y + 1, z: z)

proc roadLightNeeds*(observed: openArray[RoadPostRead]): RoadLightNeeds =
  ## Retain already built parts, and request only the missing components in observed order.
  var fenceCounts: OrderedTable[string, int]
  for post in observed:
    if post.fence != post.plannedFence:
      if post.plannedFence == "":
        return RoadLightNeeds(reason: "invalid recorded roadside fence")
      inc fenceCounts.mgetOrPut(post.plannedFence, 0)
    if post.lamp != "torch": inc result.torches
  for item, count in fenceCounts: result.fences.add PostFenceNeed(item: item, count: count)
