## Inspect the observed ground and adjoining columns before felling a tree.

import
  std/[options, strutils, tables],
  ../[terrain_skills, tree_skills],
  ./[crown, planting]

type
  CrownGround* = object
    observed*, rooted*, foreignLogs*, construction*: bool

  RootedTree* = object
    x*, y*, z*: int
    species*: string
    cells*: seq[ObservedTrunk]
    top*, height*, logCount*: int

  RootedTreeInspection* = object
    tree*: Option[RootedTree]
    problem*: string

proc rootSurveyBounds*(tree: TreeCrown): tuple[low, high: TerrainCell] =
  ## Observe the roots, their support and the neighboring base of the trunk.
  let (low, high) = tree.trunkBounds()
  (low: (low.x - 1, low.y - 1, low.z - 1),
    high: (high.x + 1, low.y + 2, high.z + 1))

proc observesRootGround*(tree: TreeCrown, survey: ObservedBox): bool =
  ## An omitted block only means air inside the observed volume.
  let (low, high) = tree.rootSurveyBounds()
  tree.columns.len > 0 and low.x >= survey.low.x and low.y >= survey.low.y and low.z >= survey.low.z and
    high.x <= survey.high.x and high.y <= survey.high.y and high.z <= survey.high.z

proc rootedGround*(tree: TreeCrown, survey: ObservedBox): CrownGround =
  ## Distinguish an unavailable survey from soil or adjoining blocks.
  if not tree.observesRootGround(survey): return
  result.observed = true
  result.rooted = true
  for column in tree.columns:
    let (rootX, baseY, rootZ) = (column.base.x, column.base.y, column.base.z)
    if not survey.blocks.getOrDefault((rootX, baseY - 1, rootZ)).rootSoil:
      result.rooted = false
    for dx in -1..1:
      for dz in -1..1:
        let (x, z) = (rootX + dx, rootZ + dz)
        if tree.nearRoots(x, z, 0): continue
        for dy in 0..2:
          let name = survey.blocks.getOrDefault((x, baseY + dy, z))
          if dy <= 1 and name.endsWith("_log"): result.foreignLogs = true
          if (dx == 0 or dz == 0) and name.constructedNearTree: result.construction = true

proc inspectRootedTree*(seed: TreeCell, survey: ObservedBox; requireTallSeed = false): RootedTreeInspection =
  ## Verify the same natural trunk and crown for harvesting and site clearance.
  let
    name = survey.blocks.getOrDefault((seed.x, seed.y, seed.z))
    species = name.logSpecies()
  if species == "": return RootedTreeInspection(problem: "not an unstripped log")
  var base = seed
  while base.y > survey.low.y + 1 and survey.blocks.getOrDefault((base.x, base.y - 1, base.z)) == name:
    dec base.y
  if base.y <= survey.low.y or survey.blocks.getOrDefault((base.x, base.y - 1, base.z)) == name:
    return RootedTreeInspection(problem: "trunk base is out of view")
  var
    neighbours: array[8, string]
    index: int
  for dx in -1..1:
    for dz in -1..1:
      if dx == 0 and dz == 0: continue
      let (x, z) = (base.x + dx, base.z + dz)
      if x in survey.low.x..survey.high.x and z in survey.low.z..survey.high.z:
        neighbours[index] = survey.blocks.getOrDefault((x, base.y, z), "air")
      inc index
  var tree = TreeCrown(base: base, top: base.y)
  let footprint = trunkFootprint(base, name, neighbours)
  if footprint.cells.len == 0: return RootedTreeInspection(problem: footprint.reason)
  for cell in footprint.cells:
    tree.columns.add TrunkColumn(base: cell)
  let ground = tree.rootedGround(survey)
  if not ground.observed: return RootedTreeInspection(problem: "tree survey is unavailable")
  if not ground.rooted: return RootedTreeInspection(problem: "trunk is not rooted in soil")
  if ground.foreignLogs or ground.construction:
    return RootedTreeInspection(problem: "trunk adjoins built or foreign blocks")
  for cell in footprint.cells:
    if survey.blocks.getOrDefault((cell.x, cell.y + 1, cell.z)) != name:
      return RootedTreeInspection(problem: "trunk is too short")
  if requireTallSeed and survey.blocks.getOrDefault((base.x, base.y + 2, base.z)) != name:
    return RootedTreeInspection(problem: "trunk is too short")
  if not tree.observeCrown(survey, name):
    return RootedTreeInspection(problem: "the top of a trunk column is outside the surveyed blocks")
  let crown = tree.profileCrown()
  if crown.height < 3: return RootedTreeInspection(problem: "trunk is too short")
  if countCrownLeaves(survey, name) < 4: return RootedTreeInspection(problem: "no living canopy")
  result.tree = some(RootedTree(x: base.x, y: base.y, z: base.z, species: species,
    cells: crown.cells, top: crown.top, height: crown.height, logCount: crown.logCount))
