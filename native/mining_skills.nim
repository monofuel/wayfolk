## Choose mining and pickup stances from observed blocks.

import
  std/[algorithm, math, options, sets, strutils, tables],
  mining_skills/ore_kinds,
  navigation/passage_search,
  terrain_skills

type
  MiningStance* = object
    x*, y*, z*: int
    aimY*, score*: float64

  MiningApproach* = object
    positions*: seq[MiningStance]
    pauseTicks*: int

  ObservedOreFace* = object
    x*, y*, z*: int
    `block`*: string
    distance*: float64

  OreFaceSurvey* = object
    ores*, pauseTicks*: int
    faces*: seq[ObservedOreFace]

proc nearestMiningStances*(spots: var seq[MiningStance], feet: Feet) =
  ## Prefer the shortest move between the actor and the verified approach cells.
  proc distance(spot: MiningStance): float =
    let x = spot.x.float + 0.5 - feet.x
    let y = spot.y.float - feet.y
    let z = spot.z.float + 0.5 - feet.z
    x*x + y*y + z*z
  spots.sort(proc(a, b: MiningStance): int = cmp(distance(a),distance(b)))

const
  Fluids = ["water", "lava", "flowing_water", "flowing_lava", "bubble_column"]
  AimHeights = [0.5, 0.1, 0.9]
  NaturalStone = ["stone", "deepslate", "granite", "diorite", "andesite", "tuff"]

proc contains*(box: ObservedBox, cell: TerrainCell): bool =
  ## Check the full support or ray point against the observed volume.
  cell.x in box.low.x..box.high.x and cell.y in box.low.y..box.high.y and cell.z in box.low.z..box.high.z

proc openMiningCell(name: string): bool =
  ## Missing entries inside a complete survey are ordinary air.
  name in ["", "air", "cave_air"]

proc naturalMiningSupport(name: string): bool =
  ## Predict a drop settling on observed stone or an intact ore support.
  name in NaturalStone or name == "bedrock" or name.miningBlockName()

proc observedOreFaces*(survey: ObservedBox, actor: Feet): OreFaceSurvey =
  ## Recognize nearby exposed mineral faces without choosing buried ore or removing protections.
  result.pauseTicks = survey.blocks.len div 512
  for cell, name in survey.blocks:
    if not name.miningBlockName() or not survey.contains(cell): continue
    inc result.ores
    let (x, y, z) = cell
    for (dx, dy, dz) in Neighbours:
      let adjacent = (x + dx, y + dy, z + dz)
      if not survey.contains(adjacent) or not survey.blocks.getOrDefault(adjacent).openMiningCell(): continue
      let
        awayX = x.float64 + 0.5 - actor.x
        awayY = y.float64 + 0.5 - actor.y
        awayZ = z.float64 + 0.5 - actor.z
      result.faces.add ObservedOreFace(x: x, y: y, z: z, `block`: name,
        distance: awayX*awayX + awayY*awayY + awayZ*awayZ)
      break
  result.faces.sort(proc(a, b: ObservedOreFace): int =
    cmp((a.distance, a.x, a.y, a.z), (b.distance, b.x, b.y, b.z)))

proc miningRayClear*(survey: ObservedBox, eye: Feet, ore: TerrainCell, height: float64, blockAt: auto): bool =
  ## Trace the established ore aim line through observed air, ending at the requested ore.
  for step in 1..32:
    let fraction = step.float64 / 32.0
    let cell: TerrainCell = (floor(eye.x + (ore.x.float64 + 0.5 - eye.x) * fraction).int,
      floor(eye.y + (ore.y.float64 + height - eye.y) * fraction).int,
      floor(eye.z + (ore.z.float64 + 0.5 - eye.z) * fraction).int)
    if cell == ore: return true
    if not survey.contains(cell) or not blockAt(cell).openMiningCell(): return false
  false

proc supportedFace(survey: ObservedBox, feet, ore: TerrainCell): bool =
  ## Reject the target itself as floor, partial fence supports and surrounding fluids.
  let (x, y, z) = feet
  let floor = (x, y - 1, z)
  if floor == ore or not survey.contains(floor) or not survey.contains((x, y + 2, z)): return false
  let support = survey.blocks.getOrDefault(floor)
  if support.openMiningCell() or support in Fluids or support.passableBody() or
      support.endsWith("_fence") or support.endsWith("_wall") or support.endsWith("_fence_gate"):
    return false
  if not survey.blocks.getOrDefault(feet).openMiningCell() or
      not survey.blocks.getOrDefault((x, y + 1, z)).openMiningCell(): return false
  for (dx, dy, dz) in Neighbours:
    if survey.blocks.getOrDefault((x + dx, y + dy, z + dz)) in Fluids or
        survey.blocks.getOrDefault((x + dx, y + dy + 1, z + dz)) in Fluids: return false
  true

proc miningApproaches*(survey: ObservedBox, ore: TerrainCell, eyeHeight, reach: float64, pickup: bool): MiningApproach =
  ## Rank observed standing cells that can see and reach the target, or collect its drops.
  var inspected = 0
  for dx in -2..2:
    for dz in -2..2:
      for dy in -2..1:
        let feet: TerrainCell = (ore.x + dx, ore.y + dy, ore.z + dz)
        if not survey.supportedFace(feet, ore): continue
        inc inspected
        let eye = Feet(x: feet.x.float64 + 0.5, y: feet.y.float64 + eyeHeight, z: feet.z.float64 + 0.5)
        for height in AimHeights:
          let distance = sqrt(dx.float64^2 + (dy.float64 + eyeHeight - height)^2 + dz.float64^2)
          if distance <= reach - 0.3 and (pickup or survey.miningRayClear(eye, ore, height,
              proc(cell: TerrainCell): string = survey.blocks.getOrDefault(cell))):
            result.positions.add MiningStance(x: feet.x, y: feet.y, z: feet.z, aimY: ore.y.float64 + height,
              score: distance + 0.25 * abs(dy).float64)
            break
          if pickup: break
  # Preserve the game-tick breaks of the previous stance scan.
  result.pauseTicks = inspected div 8
  result.positions.sort(proc(a, b: MiningStance): int = cmp(a.score, b.score))

proc pickupApproaches*(survey: var ObservedBox, ore: TerrainCell, feet: Feet, domain: Option[PassageDomain],
    eyeHeight, reach: float64): MiningApproach =
  ## Predict only the observed ore leaving the detached survey, then require connected pickup access.
  if not survey.contains(ore): return
  if domain.isSome and not domain.get().contains(Feet(x: ore.x.float64 + 0.5, y: ore.y.float64,
      z: ore.z.float64 + 0.5)): return
  var floor = (ore.x, ore.y - 1, ore.z)
  while survey.contains(floor) and survey.blocks.getOrDefault(floor).openMiningCell():
    dec floor[1]
  let support = survey.blocks.getOrDefault(floor)
  if not survey.contains(floor) or not support.naturalMiningSupport(): return

  survey.blocks.del(ore)
  let reachable = reachablePassages(survey, feet, domain)
  let approaches = survey.miningApproaches(ore, eyeHeight, reach, true)
  result.pauseTicks = approaches.pauseTicks + int(reachable.len >= 11)
  var reached: HashSet[TerrainCell]
  for point in reachable: reached.incl point.cell
  for spot in approaches.positions:
    if (spot.x, spot.y, spot.z) in reached and abs(spot.x - ore.x) <= 1 and abs(spot.z - ore.z) <= 1 and
        floor[1] + 1 in spot.y..spot.y + 1:
      result.positions.add spot
