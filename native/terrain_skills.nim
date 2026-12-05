## Validate observed standing space for survival skills.

import
  std/[algorithm, math, options, strutils, tables],
  tree_skills

type
  TerrainCell* = tuple[x, y, z: int]
  ObservedBox* = object
    low*, high*: TerrainCell
    blocks*: Table[TerrainCell, string]
  Feet* = object
    x*, y*, z*: float
  TreeStand* = object
    x*, z*, score*: float
    y*: int
  TreeCutReach* = enum
    reachableCut, aboveReach, outsideReach

const
  ClearableCover = ["leaves", "grass", "fern", "flower", "tulip", "orchid",
    "allium", "bluet", "daisy", "poppy", "dandelion", "bush", "sapling", "vine", "snow"]
  Plants = ["grass", "fern", "flower", "tulip", "orchid", "allium",
    "bluet", "daisy", "poppy", "dandelion", "sapling", "vine", "bush",
    "wheat", "carrots", "potatoes", "beetroots", "_stem"]
  UnsafeSupports = ["farmland", "magma_block", "campfire", "soul_campfire",
    "cactus", "pointed_dripstone", "powder_snow", "scaffolding"]
  Neighbours* = [(0, -1, 0), (0, 1, 0), (0, 0, -1), (0, 0, 1), (-1, 0, 0), (1, 0, 0)]

proc clearableCover*(name: string): bool =
  ## Recognize the existing thin cover that an ordinary break or walk can clear.
  if name == "grass_block": return false
  for cover in ClearableCover:
    if cover in name: return true

proc passableBody*(name: string): bool =
  ## Recognize space through which ordinary movement can pass.
  if name in ["air", "snow", "torch", "wall_torch", "sugar_cane"] or
      name.endsWith("_sign") or "_door" in name:
    return true
  if name == "grass_block" or "leaves" in name: return false
  for plant in Plants:
    if plant in name: return true

proc hazardous*(name: string): bool =
  ## Reject known fluids, hot blocks and blocks that hurt on contact.
  name in ["water", "flowing_water", "bubble_column", "magma_block", "powder_snow", "cactus",
    "sweet_berry_bush", "wither_rose", "pointed_dripstone"] or "lava" in name or "fire" in name

proc openCell(name: string): bool =
  ## An absent entry inside a successfully read box means air.
  name in ["", "air", "cave_air"]

proc clearBody*(name: string): bool =
  ## A naturally open movement cell excludes doors and hazards.
  name.openCell or (name.passableBody and not name.hazardous and "door" notin name)

proc clearSupport*(name: string): bool =
  ## Require dry ground the actor can use as a stable standing surface.
  not name.openCell and not name.passableBody and not name.hazardous and name notin UnsafeSupports and
    not name.endsWith("_fence") and not name.endsWith("_wall") and not name.endsWith("_fence_gate") and
    not name.endsWith("_bed") and "chest" notin name and "barrel" notin name and "shulker" notin name

proc observedStanding*(bounds: ObservedBox, cell: TerrainCell, blockAt: auto): bool =
  ## Keep both body cells and the floor inside the observation and away from hazards.
  let (x, y, z) = cell
  if x notin bounds.low.x..bounds.high.x or z notin bounds.low.z..bounds.high.z or
      y - 1 < bounds.low.y or y + 1 > bounds.high.y: return false
  if not blockAt((x, y - 1, z)).clearSupport or
      not blockAt(cell).clearBody or not blockAt((x, y + 1, z)).clearBody:
    return false
  for (dx, dy, dz) in Neighbours:
    if blockAt((x + dx, y + dy, z + dz)).hazardous or
        blockAt((x + dx, y + 1 + dy, z + dz)).hazardous: return false
  true

proc standable*(survey: ObservedBox, cell: TerrainCell): bool =
  ## Read the same rule from a previously captured sparse survey.
  observedStanding(survey, cell, proc(p: TerrainCell): string = survey.blocks.getOrDefault(p))

proc clearBodyAt*(survey: ObservedBox, cell: TerrainCell): bool =
  ## Test stair headroom only when the whole cell was inside the survey.
  let (x, y, z) = cell
  x in survey.low.x..survey.high.x and y in survey.low.y..survey.high.y and
    z in survey.low.z..survey.high.z and survey.blocks.getOrDefault(cell).clearBody()

proc treeStands*(survey: ObservedBox, tree: TreeCrown, current: Feet): seq[TreeStand] =
  ## Rank actual standing cells near the selected trunk by distance from the actor.
  let groundY = floor(current.y + 0.05).int
  for dx in -2..2:
    for dz in -2..2:
      for dy in -3..3:
        let cell: TerrainCell = (tree.base.x + dx, groundY + dy, tree.base.z + dz)
        if tree.nearRoots(cell.x, cell.z, 0) or not survey.standable(cell): continue
        let feet = Feet(x: cell.x.float + 0.5, y: cell.y.float, z: cell.z.float + 0.5)
        let
          x = feet.x - current.x
          y = feet.y - current.y
          z = feet.z - current.z
        result.add TreeStand(x: feet.x, y: cell.y, z: feet.z, score: x * x + y * y + z * z)
  result.sort(proc(a, b: TreeStand): int = cmp(a.score, b.score))

type ScaffoldStand* = object
  stand*: TreeStand
  lift*: int

const ScaffoldSoils = ["dirt", "grass_block", "coarse_dirt", "rooted_dirt", "podzol", "mycelium"]

proc naturalFieldGround*(name: string): bool =
  ## Recognize the natural soil and stone previously used for field placement.
  name in ScaffoldSoils or name in ["moss_block", "mud", "stone", "deepslate", "granite",
    "diorite", "andesite", "tuff"]

proc fieldStationFloor*(expected, blockName, above, floor: string, dry, falling: bool,
    naturalOnly = true): string =
  ## Confirm the same floor and headroom from the server's actual cell observations.
  if blockName == expected and above == "air" and dry and not falling and
      (if naturalOnly: floor.naturalFieldGround() else: floor.clearSupport()):
    floor
  else:
    ""

proc scaffoldSoil*(blockName: string): bool =
  ## Identify the ordinary soils used by companion tree scaffolds.
  blockName in ScaffoldSoils

proc treeCutReach*(cell: TreeCell, feet: Feet, eyeHeight, reach: float): TreeCutReach =
  ## Resolve a cut from the reached feet using the same geometry as the lift planner.
  if treeLift(cell.x, cell.y, cell.z, feet.x, feet.y, feet.z, eyeHeight, reach, 0).isSome:
    reachableCut
  elif cell.y.float > feet.y:
    aboveReach
  else:
    outsideReach

proc wholeTrunkReach*(tree: TreeCrown, feet: Feet, eyeHeight, reach: float): bool =
  ## Test the actual endpoints of each column from the same standing position.
  for column in tree.columns:
    let top = TreeCell(x: column.base.x, y: column.top.get(tree.top), z: column.base.z)
    if treeCutReach(column.base, feet, eyeHeight, reach) != reachableCut or
        treeCutReach(top, feet, eyeHeight, reach) != reachableCut: return false
  true

proc directTreeStands*(tree: TreeCrown, stands: openArray[TreeStand], target: Option[TreeCell],
    skip: Option[Feet], eyeHeight, reach: float): seq[TreeStand] =
  ## Preserve the surveyed order and use the reach of the cut being planned.
  for stand in stands:
    let feet = Feet(x: stand.x, y: stand.y.float, z: stand.z)
    if skip.isSome:
      let origin = skip.get()
      let
        dx = feet.x - origin.x
        dy = feet.y - origin.y
        dz = feet.z - origin.z
      if dx * dx + dy * dy + dz * dz <= 0.0625: continue
    if target.isSome:
      let cell = target.get()
      if treeCutReach(cell, feet, eyeHeight, reach) != reachableCut:
        continue
    elif not wholeTrunkReach(tree, feet, eyeHeight, reach):
      continue
    result.add stand

proc scaffoldStands*(tree: TreeCrown, stands: openArray[TreeStand],
    eyeHeight, reach: float, maximumLift: int): seq[ScaffoldStand] =
  ## Prefer the smallest lift that reaches all selected columns, then the nearest stance.
  for stand in stands:
    if abs(stand.y - tree.base.y) > 1: continue
    var lift = 0
    for column in tree.columns:
      let need = treeLift(column.base.x, column.top.get(tree.top), column.base.z, stand.x,
        stand.y.float, stand.z, eyeHeight, reach, maximumLift)
      if need.isNone:
        lift = -1
        break
      lift = max(lift, need.get())
    if lift > 0: result.add ScaffoldStand(stand: stand, lift: lift)
  result.sort(proc(a, b: ScaffoldStand): int =
    ## Prefer the smaller temporary structure before comparing its approach distance.
    result = cmp(a.lift, b.lift)
    if result == 0: result = cmp(a.stand.score, b.stand.score))

proc clearScaffoldShaft*(survey: ObservedBox, column: TreeCell, height: int, trunk: string): bool =
  ## Require a fully observed empty column with only the recognized terrain beside it.
  let (x, y, z) = (column.x, column.y, column.z)
  if x - 1 < survey.low.x or x + 1 > survey.high.x or y < survey.low.y or
      y + height > survey.high.y or z - 1 < survey.low.z or z + 1 > survey.high.z:
    return false
  for dy in 0..height:
    if (x, y + dy, z) in survey.blocks: return false
    for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)]:
      let blockName = survey.blocks.getOrDefault((x + dx, y + dy, z + dz))
      if blockName != "" and not blockName.scaffoldSoil() and blockName notin ["stone", "deepslate", trunk]:
        return false
  true
