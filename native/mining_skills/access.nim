## Choose distinct prospecting approaches from the actual retained heading.

import
  std/[math, options, sets],
  ../terrain_skills,
  ../navigation/[passage_search, recorded_routes],
  ./observed_block

type
  ProspectHeading* = array[2, int]

  AccessFaceKind* = enum
    unseenAccess, openAccess, stoneAccess, soilAccess, oreAccess, blockedAccess

  AccessCutState* = enum
    accessCutUnobserved, accessCutIntact, accessCutChanged, accessCutOpen

  AccessClearance* = enum
    accessObstructed, accessAir, accessNaturalBlock

  AccessAction* = enum
    advanceOpenFace, refuseHiddenFace, handOffOre, refuseUnsafeFace, cutAccessStone, cutAccessSoil

  AccessPlanProgress* = object
    planned*, pending*, opened*: bool
    steps*: int

  AccessRefusal* = enum
    accessRefusalUnchanged, accessRefusalRetain, accessRefusalMissingDestination, accessRefusalRelease

  AccessPosition* = object
    x*, y*, z*: int

  AccessOpening* = object
    x*, y*, z*: int
    `block`*: string

  AccessDestination* = object
    x*, z*: float
    y*: int

  AccessCandidate* = object
    heading*: seq[int]
    destination*: AccessDestination
    support*: AccessPosition
    cells*: seq[AccessPosition]
    key*: string

  AccessLanding* = object
    target*: Feet
    cell*: TerrainCell
    window*: ObservedBox

const
  CardinalHeadings = [[1, 0], [0, 1], [-1, 0], [0, -1]]
  AccessStone = ["stone", "deepslate", "granite", "diorite", "andesite", "tuff"]
  AccessSoil = ["grass_block", "dirt", "coarse_dirt", "rooted_dirt", "podzol", "mycelium"]
  AccessFloorBias = 0.05
  AccessFloorTolerance = 0.2
  AccessLandingRadius* = 0.2
  AccessLandingSurveyRadius = 2

proc accessFloor(y: float): int =
  ## Retain the vertical grid shared by prospecting candidates and refused destinations.
  floor(y + AccessFloorBias).int

proc groundedForProspecting*(feet: Feet, grounded: bool): bool =
  ## Start excavation only at observed grounded feet on the existing stair grid.
  grounded and abs(feet.y - accessFloor(feet.y).float) <= AccessFloorTolerance

proc accessLanding*(target: Feet): Option[AccessLanding] =
  ## Keep the selected stance and its exact floor, headroom and surrounding observation.
  if floor(target.y) != target.y: return
  let (x, y, z) = (floor(target.x).int, target.y.int, floor(target.z).int)
  let radius = AccessLandingSurveyRadius
  some(AccessLanding(target: target, cell: (x, y, z),
    window: ObservedBox(low: (x - radius, y - 1, z - radius), high: (x + radius, y + 2, z + radius))))

proc supportedAccessLanding*(landing: AccessLanding, survey: ObservedBox): bool =
  ## Use only the complete landing observation to confirm floor and clearance.
  survey.low == landing.window.low and survey.high == landing.window.high and survey.standable(landing.cell)

proc reachedAccessLanding*(landing: AccessLanding, actual: Feet, grounded: bool): bool =
  ## Count a stair only within the existing exact-level walking tolerance.
  let target = landing.target
  reachedRouteEndpoint((actual.x, actual.y, actual.z), (target.x, target.y, target.z),
    AccessLandingRadius, grounded, true)

proc hasAccessWork*(progress: AccessPlanProgress): bool =
  ## Continue checking an already selected face, an issued cut or a reached step.
  progress.planned or progress.pending or progress.steps > 0

proc accessRefusal*(progress: AccessPlanProgress, destinationKnown: bool): AccessRefusal =
  ## Permit a different passage only when the refused plan owns no cut, opening or reached step.
  if progress.pending or progress.opened or progress.steps > 0: return accessRefusalRetain
  if not progress.planned: return accessRefusalUnchanged
  if not destinationKnown: return accessRefusalMissingDestination
  accessRefusalRelease

proc refusedAccessKey*(destination: Feet): string =
  ## Encode the exact plan destination using the existing prospecting column and height.
  passageKey((floor(destination.x).int, accessFloor(destination.y), floor(destination.z).int))

proc accessFaceKind*(blockName: string, ore: bool): AccessFaceKind =
  ## Classify the accessed face from the actor's current block observation.
  if blockName.len == 0: unseenAccess
  elif blockName in ["air", "cave_air", "void_air"]: openAccess
  elif ore: oreAccess
  elif blockName in AccessStone: stoneAccess
  elif blockName in AccessSoil: soilAccess
  else: blockedAccess

proc besideAccessSupport*(support: AccessPosition, stationX, stationZ: float): bool =
  ## Stations keep their existing horizontal margin above and below the cut.
  abs(stationX - support.x.float) <= 1 and abs(stationZ - support.z.float) <= 1

proc accessClearance*(view: BreakObservation, ore: bool): AccessClearance =
  ## Missing block or hazard observations never establish safe clearance.
  if view.breakHazard() != "": return accessObstructed
  case accessFaceKind(view.blockName, ore)
  of openAccess: accessAir
  # The actor still handles ore as a discovery, never as an access cut.
  of stoneAccess, soilAccess, oreAccess: accessNaturalBlock
  else: accessObstructed

proc accessAction*(view: BreakObservation, ore, visible: bool): AccessAction =
  ## Separate walking through an open cell, exposing ore and cutting ordinary access.
  let kind = accessFaceKind(view.blockName, ore)
  if kind == openAccess: return advanceOpenFace
  if not visible: return refuseHiddenFace
  if kind == oreAccess: return handOffOre
  if view.breakHazard() != "": return refuseUnsafeFace
  case kind
  of stoneAccess: cutAccessStone
  of soilAccess: cutAccessSoil
  else: refuseUnsafeFace

proc accessCutState*(original, observed: string): AccessCutState =
  ## Distinguish a successfully opened access face from a missing read or a changed solid block.
  case accessFaceKind(observed, false)
  of unseenAccess: accessCutUnobserved
  of openAccess: accessCutOpen
  else:
    if observed == original: accessCutIntact else: accessCutChanged

proc accessCutIssue*(state: AccessCutState): string =
  ## Preserve the pending cut until the original face is observed open.
  case state
  of accessCutUnobserved: "the retained access cut is unavailable"
  of accessCutIntact: "the retained access cut has not finished"
  of accessCutChanged: "the retained access cut changed to another block"
  of accessCutOpen: ""

proc prospectCandidates*(actor: Feet, retained: Option[ProspectHeading],
    attempted: HashSet[string]): seq[AccessCandidate] =
  ## A retained failed face must not generate another world survey.
  let
    baseX = floor(actor.x).int
    baseY = accessFloor(actor.y)
    baseZ = floor(actor.z).int
    preferred = retained.get(default(ProspectHeading))
  var ordered: seq[ProspectHeading]
  if preferred in CardinalHeadings: ordered.add preferred
  for heading in CardinalHeadings:
    if heading != preferred: ordered.add heading
  for heading in ordered:
    let
      x = baseX + heading[0]
      z = baseZ + heading[1]
      key = passageKey((x, baseY - 1, z))
    if key in attempted: continue
    var candidate = AccessCandidate(heading: @heading, key: key,
      destination: AccessDestination(x: x.float + 0.5, y: baseY - 1, z: z.float + 0.5),
      support: AccessPosition(x: x, y: baseY - 2, z: z))
    for y in countdown(baseY + 1, baseY - 1):
      candidate.cells.add AccessPosition(x: x, y: y, z: z)
    result.add candidate
