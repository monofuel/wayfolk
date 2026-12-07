## Select and budget roadside torch posts from road geometry and actual blocks.

import
  std/[options, tables],
  ../[crafting_skills, terrain_skills],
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

  RoadPostRecovery* = object
    torch*, fence*, unknownTorch*, unknownFence*: int
    failedAt*, remainingTorch*, remainingFence*: Option[int]
    ordinary*: bool

  RoadPostShortfall* = object
    missingTorch*, missingFence*, unconfirmedTorch*, unconfirmedFence*: int
    pending*: bool

  OldPostComponent* = enum oldPostUnknown, oldPostCleared, oldPostPresent, oldPostChanged

const
  LightStride = 6
  TorchLight = 14

proc roadPostTarget*(base: RoadPost; fence, item: string): Option[RoadPost] =
  ## Address the recorded fence cell or the standing torch immediately above it.
  if fence == "": return
  if item == fence: return some(base)
  if item == "torch": return some(RoadPost(x: base.x, y: base.y + 1, z: base.z))

proc roadPostReceipt*(item, replaced, observed: string; before, after: int): WorkstationPlacement =
  ## Recognize the exact ordinary debit or the unchanged replaceable cell.
  if replaced == "" or not replaced.replaceableSite: return wpUnknown
  let blockName = if observed == replaced: "air" else: observed
  if observed != replaced and observed != item: return wpUnknown
  workstationPlacement(item, blockName, before, after)

proc oldPostComponent*(original, observed: string): OldPostComponent =
  ## Distinguish an observed cut from an untouched component and an intervening edit.
  if original == "" or observed == "": return oldPostUnknown
  if observed == "air": return oldPostCleared
  if observed == original: return oldPostPresent
  oldPostChanged

proc planRoadPostRecovery*(previous: Option[RoadPostRecovery]; fence, base, top: string;
    torches, fences: int): Option[RoadPostRecovery] =
  ## Preserve the original material balance or re-anchor only a saved unresolved remainder.
  if torches < 0 or fences < 0: return
  if previous.isSome:
    var recovery = previous.get()
    if recovery.remainingTorch.isSome:
      recovery.torch = torches + recovery.remainingTorch.get()
      recovery.fence = fences + recovery.remainingFence.get(0)
      recovery.remainingTorch = none(int)
      recovery.remainingFence = none(int)
    return some(recovery)
  if base notin [fence, "air"] or top notin ["torch", "air"]: return
  some(RoadPostRecovery(torch: torches + ord(top == "torch"), fence: fences + ord(base == fence),
    unknownTorch: ord(top == "air"), unknownFence: ord(base == "air"), ordinary: true))

proc roadPostShortfall*(recovery: RoadPostRecovery; torches, fences: int): RoadPostShortfall =
  ## Report confirmed deficits without crediting unobserved old materials.
  result.missingTorch = min(1, max(0, recovery.torch - torches))
  result.missingFence = min(1, max(0, recovery.fence - fences))
  result.unconfirmedTorch = min(1, max(recovery.unknownTorch, result.missingTorch))
  result.unconfirmedFence = min(1, max(recovery.unknownFence, result.missingFence))
  result.pending = result.unconfirmedTorch > 0 or result.unconfirmedFence > 0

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
