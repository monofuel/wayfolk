## Detect and repair supported interruptions in the measured slab-road corridor.

import
  std/[options, strformat, strutils, tables],
  ./[demolition, types, yard]

type
  SlabRoadCheck* = object
    issue*: string
    inspect*: seq[BlockPos]

proc roadTread*(blocks: Table[BlockPos, string], p: BlockPos): Option[BlockPos] =
  ## Locate the paved surface near the sampled lane without using a roof above it.
  for dy in [0, 1, -1]:
    let q: BlockPos = (p.x,p.y+dy,p.z)
    if blocks.getOrDefault(q).roadTile or blocks.getOrDefault((q.x,q.y+1,q.z)).endsWith("rail"):
      return some(q)

proc slabGap*(task: BotTask, blocks: Table[BlockPos, string], groundPos: BlockPos): string =
  ## Infer a missing slab only between matching slabs along the same surveyed approach.
  let
    a = task.roadStart
    b = task.roadCenter
    p: BlockPos = (groundPos.x,groundPos.y+1,groundPos.z)
    bed = blocks.getOrDefault(groundPos)
  if not ground(bed) or bed.roadTile: return
  for y in p.y..p.y+2:
    if not isReplaceable(blocks.getOrDefault((p.x,y,p.z))): return
  for (dx,dz) in [(1,0),(0,1)]:
    if dx == 1 and (p.x notin min(a.x,b.x)+1..<max(a.x,b.x) or abs(p.z-a.z)>1): continue
    if dz == 1 and (p.z notin min(a.z,b.z)+1..<max(a.z,b.z) or abs(p.x-b.x)>1): continue
    let item = blocks.getOrDefault((p.x-dx,p.y,p.z-dz))
    if item.endsWith("_slab") and item == blocks.getOrDefault((p.x+dx,p.y,p.z+dz)):
      return item

proc inCorridor(a,b: BlockPos, x,z: int): bool =
  ## Include both straight three-wide bands and the four corner pads of an L.
  (a.x != b.x and x in min(a.x,b.x)..max(a.x,b.x) and abs(z-a.z)<=1) or
    (a.z != b.z and z in min(a.z,b.z)..max(a.z,b.z) and abs(x-b.x)<=1) or
    (a.x != b.x and a.z != b.z and abs(x-b.x)<=1 and abs(z-a.z)<=1)

proc checkSlabRoad*(blocks: Table[BlockPos, string], center, a, b: BlockPos,
                    slabHeights: Table[BlockPos, float]): SlabRoadCheck =
  ## Audit every visible adjacent lane connection, including diagonally offset corner pads.
  var treads: Table[tuple[x,z:int],BlockPos]
  var slab = false
  for x in center.x-1..center.x+1:
    for z in center.z-1..center.z+1:
      if not inCorridor(a,b,x,z): continue
      let t = blocks.roadTread((x,center.y,z))
      if t.isSome:
        treads[(x,z)] = t.get
        slab = slab or blocks.getOrDefault(t.get).endsWith("_slab")
  if not slab: return
  if a.x != b.x and a.z != b.z and center.x == b.x and center.z == a.z:
    for x in center.x-1..center.x+1:
      for z in center.z-1..center.z+1:
        if (x,z) notin treads:
          result.issue = &"Missing slab-road corner tile at {x},{center.y},{z}."
          return
  for x in center.x-1..center.x+1:
    for z in center.z-1..center.z+1:
      if (x,z) notin treads: continue
      let
        p = treads[(x,z)]
        first = blocks.getOrDefault(p)
      for (dx,dz) in [(1,0),(0,1)]:
        let next = (x+dx,z+dz)
        if next notin treads: continue
        let
          q = treads[next]
          second = blocks.getOrDefault(q)
        if p.y == q.y or first.endsWith("_stairs") or second.endsWith("_stairs") or
            not (first.endsWith("_slab") or second.endsWith("_slab")): continue
        var exact = true
        for (point, name) in [(p,first),(q,second)]:
          if name.endsWith("_slab") and point notin slabHeights:
            if point notin result.inspect: result.inspect.add point
            exact = false
        if not exact: continue
        let
          upper = max(p.y.float + slabHeights.getOrDefault(p,1.0), q.y.float + slabHeights.getOrDefault(q,1.0))
          lower = min(p.y.float + slabHeights.getOrDefault(p,1.0), q.y.float + slabHeights.getOrDefault(q,1.0))
        if upper - lower > 1.01:
          result.issue = &"Broken slab-road transition between {p} and {q}."
          return
