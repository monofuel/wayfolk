## Field 3-block hidey-hole shelter safety check (#148 Part B).
## When no bed is reachable at dusk, the bot can dig a 3-deep hole in open
## natural ground, cap it, and wait out the night inside until dawn.

import
  std/[options, strutils, tables],
  ./[materials, mine_types, types]

const
  ShelterCapItems* = ["dirt", "cobblestone", "cobbled_deepslate"]
  ## Cap blocks that cleanly seal a hidey-hole; checked in priority order.
  ShelterGroundY* = 56.0
  ## Below this Y the ground is cave/mine context; never dig a field shelter.
  NaturalShelterGround* = ["grass_block", "dirt", "coarse_dirt", "podzol", "stone",
    "deepslate", "sand", "gravel", "clay", "mud", "snow_block"]
  ## Natural diggable ground that can form safe hidey-hole walls and floor.

proc shelterCapItem*(view: ActorView): string =
  ## Return the first carried cap block item, or "" when none is held.
  for item in ShelterCapItems:
    if view.findSlot(item) >= 0: return item
  ""

proc canDigFieldShelter*(blocks: Table[BlockPos, string], origin: BlockPos,
    hull: Option[BaseHull]): bool =
  ## True when the 3x5x3 box around origin is safe natural ground for a hidey-hole.
  if hull.isSome:
    let h = hull.get()
    if origin.x in h.minX..h.maxX and origin.z in h.minZ..h.maxZ:
      return false # never dig a hidey-hole inside our own base courtyard
  for dx in -1..1:
    for dy in -3..1:
      for dz in -1..1:
        let b = blocks.getOrDefault((origin.x + dx, origin.y + dy, origin.z + dz))
        if b in ["water", "lava", "flowing_water", "flowing_lava"] or
            isBuildingBlock(b) or b in ["farmland", "dirt_path", "rail"] or
            b.endsWith("_rail") or b.endsWith("_door") or b.endsWith("_bed") or
            b.endsWith("_sign"):
          return false
  for dy in 1..3:
    let g = blocks.getOrDefault((origin.x, origin.y - dy, origin.z))
    if g notin NaturalShelterGround: return false
  true