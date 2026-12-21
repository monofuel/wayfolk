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
  let rep = findMobBreaches(walledBox(crawlGap = true), -6, 6, 63, 68, -6, 6, (0, 64, 0))
  doAssert rep.breached and rep.kind == bkCrawl and rep.breachPos.z in 3..5
  doAssert "1-block crawl mob breach at" in rep.formatBreach()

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

echo "PASS breach_audit (#98 exterior-to-interior mob flood-fill)"
