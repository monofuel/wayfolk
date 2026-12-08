## Sequence the accepted road from original route planning to observed completion.

import
  std/options,
  ../terrain_skills,
  ./[road_materials, road_traversal]

type
  RoadConstructionAction* = enum
    roadStart, roadPlan, roadPrepare, roadSurvey, roadShovel, roadSlabs, roadBeginTiles,
    roadEditTile, roadStartWalk, roadWalkLane, roadWalkEnd, roadRetireSpur, roadComplete

  RoadConstructionFacts* = object
    requested*: bool
    tiles*: int
    demand*: Option[RoadMaterialCursor]
    walk*: Option[RoadWalkProgress]
    source*, destination*: Option[TerrainCell]

  RoadConstructionStep* = object
    action*: Option[RoadConstructionAction]
    ordinal*, tile*, slabs*: int
    target*: Option[RoadWalkTarget]
    done*: bool
    problem*: Option[string]

proc roadConstructionStep(action: RoadConstructionAction; tile = 0; slabs = 0;
    target = none(RoadWalkTarget)): RoadConstructionStep =
  ## Keep the transient action ordinal and its physical target together.
  RoadConstructionStep(action: some(action), ordinal: ord(action), tile: tile, slabs: slabs, target: target)

proc roadConstructionMaterials(facts: RoadConstructionFacts; shovelReady: bool): RoadConstructionStep =
  ## Require the completed survey, then acquire only its measured tool and slab demand.
  if facts.demand.isNone:
    return RoadConstructionStep(problem: some("the road material survey is unavailable"))
  let demand = facts.demand.get()
  if demand.failed: return RoadConstructionStep(problem: demand.reason)
  if demand.shovel and not shovelReady: return roadConstructionStep(roadShovel)
  if demand.slabs > 0: return roadConstructionStep(roadSlabs, slabs = demand.slabs)
  roadConstructionStep(roadBeginTiles)

proc roadConstructionWalk(facts: RoadConstructionFacts): RoadConstructionStep =
  ## Advance only through the existing verified lane cursor, then reach the original destination.
  if facts.walk.isNone:
    return RoadConstructionStep(problem: some("cannot verify the retained road destination"))
  let walk = facts.walk.get()
  if nextRoadWalkCell(walk).isSome: return roadConstructionStep(roadWalkLane)
  let target = roadWalkDestination(walk, facts.destination)
  if target.isNone: return RoadConstructionStep(problem: some("cannot reach the road destination"))
  roadConstructionStep(roadWalkEnd, target = target)

proc nextRoadConstruction*(previous, tile: int; successful: bool; failure: Option[string];
    facts: RoadConstructionFacts): RoadConstructionStep =
  ## Sequence the same route, material custody, physical lane proof and obsolete-spur retirement.
  if previous notin ord(low(RoadConstructionAction))..ord(high(RoadConstructionAction)):
    return RoadConstructionStep(problem: some("the road construction step is unavailable"))
  if not successful: return RoadConstructionStep(problem: failure)
  case RoadConstructionAction(previous)
  of roadStart:
    if facts.requested: roadConstructionStep(roadPlan)
    else: RoadConstructionStep(done: true)
  of roadPlan: roadConstructionStep(roadPrepare)
  of roadPrepare: roadConstructionStep(roadSurvey)
  of roadSurvey: roadConstructionMaterials(facts, false)
  of roadShovel: roadConstructionMaterials(facts, true)
  of roadSlabs: roadConstructionStep(roadBeginTiles)
  of roadBeginTiles, roadEditTile:
    if tile < facts.tiles: roadConstructionStep(roadEditTile, tile = tile + 1)
    elif facts.source.isSome: roadConstructionStep(roadStartWalk, target = some(roadEndpointTarget(facts.source.get())))
    else: RoadConstructionStep(problem: some("cannot verify the road from its starting point"))
  of roadStartWalk, roadWalkLane: roadConstructionWalk(facts)
  of roadWalkEnd:
    if facts.walk.isNone or not roadWalkComplete(facts.walk.get()):
      RoadConstructionStep(problem: some("cannot reach the road destination"))
    else: roadConstructionStep(roadRetireSpur)
  of roadRetireSpur: roadConstructionStep(roadComplete)
  of roadComplete: RoadConstructionStep(done: true)
