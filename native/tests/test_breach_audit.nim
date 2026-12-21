## Deterministic exterior-to-interior mob-breach flood-fill tests (#98).

import
  std/[strutils, tables],
  bot/[breach_audit, types]

proc walledBox(gap = false, crawlGap = false, hillside = false, closedDoor = false): Table[BlockPos, string] =
  ## Flat ground at y=63 (feet y=64), 3-high cobbled_deepslate perimeter on |x|=4 or |z|=4.
  for x in -6..6:
    for z in -6..6:
      result[(x, 63, z)] = "grass_block"
      if abs(x) == 4 and abs(z) <= 4 or abs(z) == 4 and abs(x) <= 4:
        for y in 64..66:
          result[(x, y, z)] = "cobbled_deepslate"
  if closedDoor:
    result[(0, 64, 4)] = "spruce_door"
    result[(0, 65, 4)] = "spruce_door"
  if gap:
    result.del((0, 64, 4))
    result.del((0, 65, 4))
  if crawlGap:
    result.del((0, 64, 4))
  if hillside:
    # Step up from outside (z=6 -> z=5 -> top of wall z=4 at y=66 -> drop inside).
    result[(0, 64, 6)] = "grass_block"
    result[(0, 64, 5)] = "dirt"
    result[(0, 65, 5)] = "grass_block"
    result[(0, 66, 4)] = "grass_block"

block sealedPerimeter:
  let rep = findMobBreaches(walledBox(closedDoor = true), -6, 6, 63, 68, -6, 6, (0, 64, 0))
  doAssert not rep.breached and rep.kind == bkNone and rep.wallBlocks > 40

block twoHighWallGap:
  let rep = findMobBreaches(walledBox(gap = true), -6, 6, 63, 68, -6, 6, (0, 64, 0))
  doAssert rep.breached and rep.kind == bkWalk and rep.breachPos.z in 3..5
  doAssert "mob breach at" in rep.formatBreach()

block oneHighCrawlGap:
  var terrain = walledBox(crawlGap = true)
  let rep = findMobBreaches(terrain, -6, 6, 63, 68, -6, 6, (0, 64, 0))
  doAssert rep.breached and rep.kind == bkCrawl and rep.breachPos.z in 3..5
  doAssert "1-block crawl mob breach at" in rep.formatBreach()
  doAssert terrain.isMasonryCrawlOpening(rep.breachPos)
  terrain[(0,64,3)] = "ladder"
  doAssert not terrain.isMasonryCrawlOpening(rep.breachPos)

block hillsideJumpIn:
  let rep = findMobBreaches(walledBox(hillside = true), -6, 6, 63, 68, -6, 6, (0, 64, 0))
  doAssert rep.breached and rep.kind == bkWalk

block waterfrontCrawlGap:
  var terrain = walledBox(crawlGap = true)
  for x in -6..6:
    for z in 5..6:
      terrain[(x, 63, z)] = "water"
      terrain[(x, 62, z)] = "water"
  let rep = findMobBreaches(terrain, -6, 6, 63, 68, -6, 6, (0, 64, 0))
  doAssert rep.breached and rep.kind == bkCrawl and rep.breachPos == (0, 64, 4)
  terrain[(0, 64, 4)] = "cobbled_deepslate"
  doAssert not findMobBreaches(terrain, -6, 6, 63, 68, -6, 6, (0, 64, 0)).breached

block blockDropThroughWall:
  var terrain = walledBox()
  for x in -6..6:
    for z in -6..6:
      for y in 59..62:
        terrain[(x,y,z)] = "stone"
  # The buried route climbs into the yard. Its exterior end is closed by
  # solid terrain. An exterior walker cannot drop through the wall column.
  for z in 0..4:
    let floor = 63-z
    for y in floor+1..63:
      terrain.del((0,y,z))
  doAssert not findMobBreaches(terrain,-6,6,59,68,-6,6,(0,64,0)).breached
  for z in 5..6:
    for y in 60..63:
      terrain.del((0,y,z))
  let openRoute = findMobBreaches(terrain,-6,6,59,68,-6,6,(0,64,0))
  doAssert openRoute.breached and (0,60,4) in openRoute.path

block countDarkStandingFloor:
  let terrain = {
    (0,59,0): "stone", (0,62,0): "stone",
    (1,59,0): "stone", (1,61,0): "stone",
    (2,59,0): "stone"
  }.toTable
  let light = {
    (0,60,0): 0, (0,61,0): 0, (0,62,0): 0,
    (1,60,0): 0, (1,61,0): 0, (1,62,0): 0,
    (2,60,0): 0, (2,61,0): 0, (2,62,0): 0
  }.toTable
  doAssert darkCoveredFloors(terrain,light,(0,64,0),63,4) == (1,(0,60,0))

echo "PASS breach_audit (#98 exterior-to-interior mob flood-fill)"

block mixedLintelAndMissingCourse:
  let gap: BlockPos = (0, 64, 4)
  var terrain = walledBox(crawlGap = true)
  terrain[(0,65,4)] = "stone_brick_slab"
  terrain[(-1,65,4)] = "andesite"
  doAssert terrain.masonryOpeningMaterial(gap) == "cobbled_deepslate"
  let report = findMobBreaches(terrain, -6, 6, 63, 68, -6, 6, (0,64,0))
  doAssert report.kind == bkCrawl and report.breachPos == gap
  terrain[gap] = "torch"
  let litGap = findMobBreaches(terrain, -6, 6, 63, 68, -6, 6, (0,64,0))
  doAssert litGap.breachPos == gap and litGap.hasTorch and terrain.isMasonryCrawlOpening(gap)
  terrain = walledBox(gap = true)
  doAssert terrain.masonryOpeningMaterial(gap) == ""
  for x in -2..2:
    terrain.del((x,65,4))
    terrain.del((x,66,4))
  doAssert terrain.masonryOpeningMaterial(gap) == "cobbled_deepslate"
  terrain[(0,63,5)] = "dirt_path"
  doAssert terrain.masonryOpeningMaterial(gap) == ""
