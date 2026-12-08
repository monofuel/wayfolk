## Select and budget roadside torch posts from road geometry and actual blocks.

import
  std/[options, sets, tables],
  ../[crafting_skills, placement_skills, terrain_skills],
  ./[building, road_materials, road_records, survey]

type
  LightingRoad* = object
    id*, state*: string
    width*: int
    lit*: bool

  RoadPost* = object
    x*, y*, z*: int

  RoadPostSites* = object
    current*: RoadPost
    relocation*: Option[RoadPost]

  RoadPostRead* = object
    plannedFence*, fence*, lamp*: string

  RoadLightSurveyRow* = object
    index*: int
    base*, lamp*: RoadPost
    fence*: string

  RoadLightApproach* = object
    x*, z*: float
    y*: int

  RoadPostPlacementIntent* = object
    kind*, item*, replaced*: string
    post*, x*, y*, z*, before*: int
    relocation*: bool

  RoadPostAttempt* = object
    inspect*, clearIntent*, confirmed*: bool
    reason*: Option[string]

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

  RoadPostRetry* = object
    failedAt*, remainingTorch*, remainingFence*: int
    inspectSource*: bool

  RoadPostRecoveryIssue* = object
    at*, torchShortfall*, fenceShortfall*: int
    reason*: string

  OldRoadPostCut* = object
    kind*, original*: string
    post*, x*, y*, z*: int

  OldRoadPostWork* = object
    cuts*: seq[OldRoadPostCut]
    dropRadius*: int

  RoadLightComponent* = enum lightPresent, lightReplaceable, lightObstructed
  OldPostComponent* = enum oldPostUnknown, oldPostCleared, oldPostPresent, oldPostChanged

const
  LightStride = 6
  TorchLight = 14
  RoadLightApproachDistance = 20.0
  PostRecoveryTicks = 6000
  # A freed torch can be pushed sideways by the fence collision box.
  OldPostDropRadius = 6

proc roadPostTarget*(base: RoadPost; fence, item: string): Option[RoadPost] =
  ## Address the recorded fence cell or the standing torch immediately above it.
  if fence == "": return
  if item == fence: return some(base)
  if item == "torch": return some(RoadPost(x: base.x, y: base.y + 1, z: base.z))

proc roadLightSurveyRow*(index: int; base: RoadPost; fence: string): RoadLightSurveyRow =
  ## Request a read of the saved fence position and the standing lamp immediately above it.
  RoadLightSurveyRow(index: index, base: base, lamp: RoadPost(x: base.x, y: base.y + 1, z: base.z), fence: fence)

proc roadLightApproach*(base: RoadPost; actorX, actorZ: float): Option[RoadLightApproach] =
  ## Keep the existing approach to the center of the post column when it is farther away.
  let
    x = base.x.float + 0.5
    z = base.z.float + 0.5
    dx = x - actorX
    dz = z - actorZ
  if dx * dx + dz * dz > RoadLightApproachDistance * RoadLightApproachDistance:
    result = some(RoadLightApproach(x: x, y: base.y, z: z))

proc roadLightRead*(row: RoadLightSurveyRow; fence, lamp: string): Option[RoadPostRead] =
  ## Accept a pair of observed block names, preserving unavailable reads as unknown.
  if fence != "" and lamp != "":
    result = some(RoadPostRead(plannedFence: row.fence, fence: fence, lamp: lamp))

proc roadLightComponent*(item, observed: string): RoadLightComponent =
  ## Classify a cell in a successful site survey, whose sparse air cells have no name.
  if item == "": return lightObstructed
  if item == observed: return lightPresent
  if observed.replaceableSite: return lightReplaceable
  lightObstructed

proc roadPostLit*(fence, observedFence, observedLamp: string): bool =
  ## Confirm the intended fence and its standing torch.
  fence != "" and observedFence == fence and observedLamp == "torch"

proc roadPostLit*(post: RoadPost; fence: string; observed: Table[RoadPost, string]): bool =
  ## Confirm a standing torch directly on the intended fence in one observed column.
  let lamp = RoadPost(x: post.x, y: post.y + 1, z: post.z)
  roadPostLit(fence, observed.getOrDefault(post), observed.getOrDefault(lamp))

proc roadPostReceipt*(item, replaced, observed: string; before, after: int): WorkstationPlacement =
  ## Recognize the exact ordinary debit or the unchanged replaceable cell.
  if replaced == "" or not replaced.replaceableSite: return wpUnknown
  let blockName = if observed == replaced: "air" else: observed
  if observed != replaced and observed != item: return wpUnknown
  workstationPlacement(item, blockName, before, after)

proc roadPostPlacementIntent*(target, cell: RoadPost, post: int, relocation: bool;
    item, replaced: string; before: int): Option[RoadPostPlacementIntent] =
  ## Save the exact component cell and ordinary stock observed before the action.
  if target != cell or post <= 0 or item == "" or replaced == "" or not replaced.replaceableSite or before <= 0:
    return
  some(RoadPostPlacementIntent(kind: "road post placement", item: item, replaced: replaced, post: post,
    x: cell.x, y: cell.y, z: cell.z, before: before, relocation: relocation))

proc roadPostAttempt*(applied: bool; failure, observationIssue: Option[string];
    receipt: Option[WorkstationPlacement]): RoadPostAttempt =
  ## Read the world after a potential debit and keep an unconfirmed intent pending.
  if receipt.isNone:
    if ordinaryPlacementNeedsSlotRefresh(applied, failure.get("")):
      return RoadPostAttempt(clearIntent: true, reason: failure)
    return RoadPostAttempt(inspect: true)
  if receipt.get() == wpUnknown:
    return RoadPostAttempt(reason: some(observationIssue.get(failure.get("the road post placement is unconfirmed"))))
  RoadPostAttempt(clearIntent: true, confirmed: receipt.get() == wpConfirmed, reason: failure)

proc oldPostComponent*(original, observed: string): OldPostComponent =
  ## Distinguish an observed cut from an untouched component and an intervening edit.
  if original == "" or observed == "": return oldPostUnknown
  if observed == "air": return oldPostCleared
  if observed == original: return oldPostPresent
  oldPostChanged

proc oldRoadPostWork*(base: RoadPost; fence: string; index: int): OldRoadPostWork =
  ## Address the torch before cutting its fence so both have individual receipts.
  result.dropRadius = OldPostDropRadius
  for (y, item) in [(base.y + 1, "torch"), (base.y, fence)]:
    result.cuts.add OldRoadPostCut(kind: "recovering owned torch post", original: item,
      post: index, x: base.x, y: y, z: base.z)

proc oldRoadPostStances*(blocks: Table[TerrainCell, string]; base: RoadPost): seq[RoadPost] =
  ## Offer the existing cardinal approaches where the observed actor can stand.
  let y = base.y
  for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
    let (x, z) = (base.x + dx, base.z + dz)
    let floor = blocks.getOrDefault((x, y - 1, z))
    if floor == "" or floor.passableBody: continue
    if blocks.getOrDefault((x, y, z)).replaceableSite and blocks.getOrDefault((x, y + 1, z)).replaceableSite:
      result.add RoadPost(x: x, y: y, z: z)

proc inOldRoadPostDropScope*(base: RoadPost; x, z: float): bool =
  ## Keep the same horizontal drop scope centered on the old post.
  let (dx, dz) = (x - base.x.float - 0.5, z - base.z.float - 0.5)
  dx * dx + dz * dz <= (OldPostDropRadius * OldPostDropRadius).float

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

proc retryRoadPostRecovery*(recovery: RoadPostRecovery; torches, fences, tick: int): Option[RoadPostRetry] =
  ## Persist only unresolved material and keep the original observation window.
  let balance = roadPostShortfall(recovery, torches, fences)
  if not balance.pending: return
  let start = min(tick, recovery.failedAt.get(tick))
  some(RoadPostRetry(failedAt: start, remainingTorch: balance.missingTorch,
    remainingFence: balance.missingFence, inspectSource: tick - start >= PostRecoveryTicks))

proc roadPostRecoveryIssue*(recovery: RoadPostRecovery; torches, fences, tick: int): Option[RoadPostRecoveryIssue] =
  ## Report unresolved materials from the final inventory without crediting them.
  let balance = roadPostShortfall(recovery, torches, fences)
  if balance.pending:
    return some(RoadPostRecoveryIssue(at: tick, torchShortfall: balance.unconfirmedTorch,
      fenceShortfall: balance.unconfirmedFence,
      reason: "old post materials could not all be confirmed; missing drops were not replaced"))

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

proc selectRoadLightSite*(box: ObservedBox, anchor: RoadPost;
    unavailable: proc(column: RoadColumn): bool): Option[RoadPost] =
  ## Keep the first supported site outside occupied roads and protected ground.
  let y = anchor.y
  for (dx, dz) in [(0, 1), (0, -1), (1, 0), (-1, 0)]:
    let (x, z) = (anchor.x + dx, anchor.z + dz)
    if x notin box.low.x..box.high.x or z notin box.low.z..box.high.z or
        y < box.low.y or y + 3 > box.high.y:
      continue
    if box.blocks.getOrDefault((x, y, z)).naturalFloor and
        box.blocks.getOrDefault((x, y + 1, z)).replaceableSite and
        box.blocks.getOrDefault((x, y + 2, z)).replaceableSite and
        box.blocks.getOrDefault((x, y + 3, z)).replaceableSite and not unavailable((x, z)):
      return some(RoadPost(x: x, y: y + 1, z: z))

proc roadPostRelocationSites*(box: ObservedBox; posts: openArray[RoadPostSites]; moving: int;
    occupied: proc(column: RoadColumn): bool): seq[RoadPost] =
  ## Preserve the old post's height and nearest cardinal preference.
  if moving notin 0..posts.high: return
  let old = posts[moving].current
  var blocked: HashSet[RoadColumn]
  for i, post in posts:
    if i == moving: continue
    blocked.incl (post.current.x, post.current.z)
    if post.relocation.isSome:
      let pending = post.relocation.get()
      blocked.incl (pending.x, pending.z)

  let y = old.y
  if y - 1 < box.low.y or y + 2 > box.high.y: return
  proc observed(cell: TerrainCell): string =
    ## Missing observations supply no foundation.
    box.blocks.getOrDefault(cell)

  for radius in 1..3:
    for (dx, dz) in [(-radius, 0), (radius, 0), (0, -radius), (0, radius)]:
      let (x, z) = (old.x + dx, old.z + dz)
      if (x, z) in blocked or occupied((x, z)) or
          x notin box.low.x..box.high.x or z notin box.low.z..box.high.z: continue
      if observed((x, y - 1, z)).naturalFloor and observed((x, y, z)).replaceableSite and
          observed((x, y + 1, z)).replaceableSite and observed((x, y + 2, z)).replaceableSite and
          roadRecessibleGround((x, y - 1, z), observed):
        result.add RoadPost(x: x, y: y, z: z)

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
