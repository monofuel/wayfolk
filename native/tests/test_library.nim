## Ensure the entrance seals without obstructing the level-30 bookshelf ring.
import
  std/tables,
  bot/[blueprints, types]

for direction in 0..3:
  let bp = enchantingBuildingBlueprint("spruce").rotateBlueprint(direction)
  var
    blocks: Table[BlockPos,string]
    counts: CountTable[string]
  for c in bp.cells:
    let p = (c.dx,c.dy,c.dz)
    doAssert p notin blocks
    blocks[p] = c.item
    counts.inc c.item
    if c.item == "spruce_door":
      doAssert c.facing == ["south","west","north","east"][direction]
      doAssert p == [(3,1,0),(6,1,3),(3,1,6),(0,1,3)][direction]
      doAssert (c.dx,2,c.dz) notin blocks
  doAssert counts["spruce_door"] == 1
  doAssert counts["spruce_fence"] == 6
  doAssert counts["bookshelf"] == 15
  for x in 0..6:
    for z in 0..6:
      doAssert blocks[(x,4,z)] == "spruce_planks"
      if x in 2..4 and z in 2..4:
        doAssert (x,2,z) notin blocks
        if (x,z) != (3,3): doAssert (x,1,z) notin blocks
      if x in [0,6] or z in [0,6]:
        doAssert (x,1,z) in blocks and (x,3,z) in blocks
        if blocks[(x,1,z)] != "spruce_door": doAssert (x,2,z) in blocks
